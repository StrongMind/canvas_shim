require 'socket'

module MonitoringService
  DEAD_WORKER_GRACE = 5.minutes
  WORKER_HOST_IP = /\Aip-(\d+-\d+-\d+-\d+)\./

  def self.alert_long_running_jobs
    jobs = Delayed::Job.where('locked_at <= ?', 12.hours.ago)
    if jobs.any?
      Rails.logger.warn "[JOB QUEUE] #{jobs.count} delayed #{"job".pluralize(jobs.count)} running for more than 12 hours. Original Job IDs: #{jobs.pluck(:id)}"
      MonitoringService.requeue_long_running_jobs(jobs)
    end
  end

  def self.requeue_long_running_jobs(jobs)
    jobs.each do |job|
      job.update!(run_at: 15.minutes.from_now, locked_by: nil, locked_at: nil, attempts: 0)
    end
  end

  # inst-jobs only unlocks a dead worker's jobs when a new worker starts with the same hostname,
  # which ECS tasks rarely get. Every live worker host holds database connections, so a lock
  # whose host has none belongs to a task that is gone.
  def self.reschedule_jobs_from_dead_workers
    connection = Delayed::Job.connection
    return unless direct_database_connections?(connection)

    live_ips = connection.select_values(
      "SELECT DISTINCT host(client_addr) FROM pg_stat_activity WHERE client_addr IS NOT NULL"
    )
    dead = Delayed::Job.where("locked_by LIKE 'ip-%'").where('locked_at < ?', DEAD_WORKER_GRACE.ago)
                       .select { |job| (ip = worker_ip(job.locked_by)) && !live_ips.include?(ip) }
    return if dead.empty?

    Rails.logger.warn "[JOB QUEUE] Rescheduling #{dead.size} delayed #{"job".pluralize(dead.size)} locked by workers with no database connection. Job IDs: #{dead.map(&:id)}"
    dead.each do |job|
      # A job that kills its worker every run would otherwise be retried forever.
      max_attempts = job[:max_attempts]
      if max_attempts && job.attempts + 1 >= max_attempts
        Delayed::Job.find_by(id: job.id, locked_by: job.locked_by)&.fail!
      else
        Delayed::Job.where(id: job.id, locked_by: job.locked_by)
                    .update_all('locked_by = NULL, locked_at = NULL, attempts = attempts + 1')
      end
    end
  end

  def self.worker_ip(hostname)
    hostname[WORKER_HOST_IP, 1]&.tr('-', '.')
  end

  # Through a connection proxy every client_addr is the proxy's, and every lock would look dead.
  def self.direct_database_connections?(connection)
    own_ip = worker_ip(Socket.gethostname)
    own_ip.present? && own_ip == connection.select_value("SELECT host(inet_client_addr())")
  end
end
