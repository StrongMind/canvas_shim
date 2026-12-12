require 'json'
require 'socket'

module MonitoringService
  DEAD_WORKER_GRACE = 5.minutes
  WORKER_HOST_IP = /\Aip-(\d+-\d+-\d+-\d+)\./
  # Off until set to 'true'. Read from the database on every run, so it takes effect without a restart.
  DEAD_WORKER_SWEEP_SETTING = 'reschedule_jobs_from_dead_workers'.freeze
  # When each worker host was first seen without a database connection, kept between runs.
  DEAD_WORKER_SUSPECTS_SETTING = 'dead_worker_suspect_ips'.freeze
  # Older than this, the stored list is ignored: it's from before the sweep was off or skipping.
  DEAD_WORKER_SUSPECTS_MAX_AGE = 15.minutes
  # A job whose worker died never got to finish its attempt, so it runs again even if it allows
  # only one (progress, migration and periodic jobs do). This many runs that all lose their
  # worker means the job is what kills the worker.
  DEAD_WORKER_MAX_ATTEMPTS = 3
  DEAD_WORKER_SWEEP_LOCK = 'dead-worker-sweep'.freeze

  def self.alert_long_running_jobs
    # Also run here, on this job's own strand, so a dead-worker sweep stuck behind a dead
    # worker's lock on its strand still gets released within the hour.
    begin
      reschedule_jobs_from_dead_workers
    rescue StandardError => e
      Rails.logger.error "[JOB QUEUE] Dead-worker check failed: #{e.class}: #{e.message}"
    end

    # Held jobs are locked on purpose.
    jobs = Delayed::Job.where('locked_at <= ?', 12.hours.ago).where.not(locked_by: 'on hold')
    if jobs.any?
      Rails.logger.warn "[JOB QUEUE] #{jobs.count} delayed #{"job".pluralize(jobs.count)} running for more than 12 hours. Original Job IDs: #{jobs.pluck(:id)}"
      MonitoringService.requeue_long_running_jobs(jobs)
    end
  end

  def self.requeue_long_running_jobs(jobs)
    jobs.each do |job|
      # Only while the same lock holds: the dead-worker sweep may have released the job meanwhile.
      Delayed::Job.where(id: job.id, locked_by: job.locked_by)
                  .update_all(run_at: 15.minutes.from_now, locked_by: nil, locked_at: nil, attempts: 0)
    end
  end

  # inst-jobs only unlocks a dead worker's jobs when a new worker starts with the same hostname,
  # which ECS tasks rarely get. Every live worker host holds database connections, so a lock
  # whose host has none belongs to a task that is gone.
  def self.reschedule_jobs_from_dead_workers
    return unless setting(DEAD_WORKER_SWEEP_SETTING) == 'true'

    connection = Delayed::Job.connection
    if (reason = dead_worker_check_skip_reason(connection))
      Rails.logger.warn "[JOB QUEUE] Dead-worker check skipped: #{reason}"
      return
    end

    live_ips = connection.select_values(
      "SELECT DISTINCT host(client_addr) FROM pg_stat_activity WHERE client_addr IS NOT NULL"
    )
    locked = Delayed::Job.where("locked_by LIKE 'ip-%'").where('locked_at < ?', DEAD_WORKER_GRACE.ago).to_a
    missing_ips = locked.map { |job| worker_ip(job.locked_by) }.compact.uniq - live_ips
    # Right after a database failover, live hosts may not have reconnected yet, so a host only
    # counts as dead once it has been missing for DEAD_WORKER_GRACE, however often this runs.
    now = Time.now.to_i
    previously_missing = missing_since_from_last_run(now)
    missing_since = missing_ips.map { |ip| [ip, previously_missing.fetch(ip, now)] }.to_h
    Setting.set(DEAD_WORKER_SUSPECTS_SETTING, { 'checked_at' => now, 'missing_since' => missing_since }.to_json)
    dead_ips = missing_since.select { |_ip, since| now - since >= DEAD_WORKER_GRACE.to_i }.keys

    dead = locked.select { |job| dead_ips.include?(worker_ip(job.locked_by)) }
    outcomes = dead.map { |job| release_job_from_dead_worker(job) }
    Rails.logger.info "[JOB QUEUE] Dead-worker check: #{missing_ips.size} worker #{"host".pluralize(missing_ips.size)} without a database connection, #{dead_ips.size} missing for #{DEAD_WORKER_GRACE.inspect}. " \
                      "Rerunning #{outcomes.count(:rerun)} #{"job".pluralize(outcomes.count(:rerun))}, failed #{outcomes.count(:failed)}, errors #{outcomes.count(:error)}. " \
                      "Job IDs: #{dead.map(&:id)}"
  end

  # Returns :rerun, :failed, :error, or nil when another process changed the lock first.
  def self.release_job_from_dead_worker(job)
    dead_lock = job.locked_by
    claimed = Delayed::Job.where(id: job.id, locked_by: dead_lock)
                          .update_all(locked_by: DEAD_WORKER_SWEEP_LOCK)
    return if claimed.zero?

    begin
      rerun_or_fail_job_from_dead_worker(job, dead_lock)
    rescue StandardError => e
      # Hand the job back to the dead lock, so the next run tries again instead of the 12h sweep.
      Delayed::Job.where(id: job.id, locked_by: DEAD_WORKER_SWEEP_LOCK).update_all(locked_by: dead_lock)
      Rails.logger.error "[JOB QUEUE] Couldn't release job #{job.id} from a dead worker: #{e.class}: #{e.message}"
      :error
    end
  end

  def self.rerun_or_fail_job_from_dead_worker(job, dead_lock)
    job.last_error = "Worker host #{worker_ip(dead_lock)} went away while running this job"
    if job.attempts + 1 >= [job.max_attempts || Delayed::Settings.max_attempts, DEAD_WORKER_MAX_ATTEMPTS].max
      # Counts the last attempt the way inst-jobs does: the job's on_failure and
      # on_permanent_failure hooks run, and it moves to failed_jobs.
      job.reschedule(job.last_error)
      :failed
    else
      # Like inst-jobs' reschedule, minus on_failure: the job isn't failing, it runs again.
      job.attempts += 1
      job.run_at = job.reschedule_at
      job.unlock
      job.save!
      :rerun
    end
  end

  def self.worker_ip(hostname)
    hostname[WORKER_HOST_IP, 1]&.tr('-', '.')
  end

  # When live workers' connections can't be told apart by host, every lock would look dead.
  def self.dead_worker_check_skip_reason(connection)
    own_ip = worker_ip(Socket.gethostname)
    # Through a connection proxy every client_addr is the proxy's.
    unless own_ip.present? && own_ip == connection.select_value("SELECT host(inet_client_addr())")
      return "the database doesn't see this host's own IP, so locks can't be matched to connected hosts"
    end
    # Without it, other roles' sessions show a NULL client_addr. USAGE, because MEMBER is also
    # true for a role that doesn't inherit its privileges.
    unless connection.select_value("SELECT pg_has_role('pg_read_all_stats', 'USAGE')::text") == 'true'
      "this database role can't see other roles' client addresses (it needs pg_read_all_stats)"
    end
  end

  def self.missing_since_from_last_run(now)
    state = JSON.parse(setting(DEAD_WORKER_SUSPECTS_SETTING) || '{}')
    return {} unless state.is_a?(Hash) && now - state['checked_at'].to_i <= DEAD_WORKER_SUSPECTS_MAX_AGE.to_i

    state['missing_since'] || {}
  rescue JSON::ParserError
    {}
  end

  # Setting.get caches per process until restart.
  def self.setting(name)
    Setting.where(name: name).pluck(:value).first
  end
end
