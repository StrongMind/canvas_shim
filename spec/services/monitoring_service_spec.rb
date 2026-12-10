# The test app runs delayed_job, not inst-jobs, so these specs cover which jobs the sweep picks.
# What happens to a released job is specced in canvas-lms, against inst-jobs.
describe MonitoringService do
  def locked_job(ip, locked_at: 10.minutes.ago)
    Delayed::Job.create!(handler: '--- {}', run_at: 1.hour.ago,
                         locked_by: "ip-#{ip.tr('.', '-')}.us-west-2.compute.internal:76", locked_at: locked_at)
  end

  describe '.reschedule_jobs_from_dead_workers' do
    let(:connection) { Delayed::Job.connection }
    let(:own_ip) { '10.0.0.1' }
    let(:live_ip) { '10.0.0.2' }
    let(:dead_ip) { '10.0.0.3' }
    let(:client_ip_seen_by_database) { own_ip }
    let(:reads_all_stats) { 'true' }

    before do
      Setting.set('reschedule_jobs_from_dead_workers', 'true')
      allow(Socket).to receive(:gethostname).and_return("ip-#{own_ip.tr('.', '-')}.us-west-2.compute.internal")
      allow(connection).to receive(:select_value).and_call_original
      allow(connection).to receive(:select_value).with(/inet_client_addr/).and_return(client_ip_seen_by_database)
      allow(connection).to receive(:select_value).with(/pg_read_all_stats/).and_return(reads_all_stats)
      allow(connection).to receive(:select_values).and_call_original
      allow(connection).to receive(:select_values).with(/pg_stat_activity/).and_return([own_ip, live_ip])
      allow(described_class).to receive(:release_job_from_dead_worker).and_return(:rerun)
    end

    def sweep_twice
      2.times { described_class.reschedule_jobs_from_dead_workers }
    end

    it 'releases a job whose worker host has had no database connection for two runs' do
      job = locked_job(dead_ip)

      described_class.reschedule_jobs_from_dead_workers
      expect(described_class).not_to have_received(:release_job_from_dead_worker)

      described_class.reschedule_jobs_from_dead_workers
      expect(described_class).to have_received(:release_job_from_dead_worker).with(job).once
    end

    it 'leaves a host alone that reconnects before the second run' do
      locked_job(dead_ip)
      described_class.reschedule_jobs_from_dead_workers
      allow(connection).to receive(:select_values).with(/pg_stat_activity/).and_return([own_ip, live_ip, dead_ip])

      described_class.reschedule_jobs_from_dead_workers

      expect(described_class).not_to have_received(:release_job_from_dead_worker)
    end

    it 'does nothing until the setting is turned on' do
      Setting.where(name: 'reschedule_jobs_from_dead_workers').delete_all
      locked_job(dead_ip)

      sweep_twice

      expect(described_class).not_to have_received(:release_job_from_dead_worker)
    end

    it 'leaves jobs locked by a worker host that is still connected' do
      locked_job(live_ip)

      sweep_twice

      expect(described_class).not_to have_received(:release_job_from_dead_worker)
    end

    it 'leaves jobs locked within the last five minutes' do
      locked_job(dead_ip, locked_at: 1.minute.ago)

      sweep_twice

      expect(described_class).not_to have_received(:release_job_from_dead_worker)
    end

    it 'leaves prefetched jobs to inst-jobs' do
      job = locked_job(dead_ip)
      job.update_columns(locked_by: "prefetch:#{job.locked_by}")

      sweep_twice

      expect(described_class).not_to have_received(:release_job_from_dead_worker)
    end

    context 'when connections go through a proxy' do
      let(:client_ip_seen_by_database) { '10.9.9.9' }

      it 'releases nothing and logs why, because no worker host is visible to the database' do
        locked_job(dead_ip)
        allow(Rails.logger).to receive(:warn)

        sweep_twice

        expect(described_class).not_to have_received(:release_job_from_dead_worker)
        expect(Rails.logger).to have_received(:warn).with(/Dead-worker check skipped/).twice
      end
    end

    context "when the database role can't see other roles' client addresses" do
      let(:reads_all_stats) { 'false' }

      it 'releases nothing and logs why, because live workers under another role would look dead' do
        locked_job(dead_ip)
        allow(Rails.logger).to receive(:warn)

        sweep_twice

        expect(described_class).not_to have_received(:release_job_from_dead_worker)
        expect(Rails.logger).to have_received(:warn).with(/needs pg_read_all_stats/).twice
      end
    end
  end

  describe '.requeue_long_running_jobs' do
    it 'leaves a job alone whose lock changed after it was loaded' do
      job = locked_job('10.0.0.3', locked_at: 13.hours.ago)
      stale = Delayed::Job.where(id: job.id).to_a
      job.update_columns(locked_by: 'ip-10-0-0-4.us-west-2.compute.internal:80', locked_at: Time.now)

      described_class.requeue_long_running_jobs(stale)

      expect(job.reload.locked_by).to eq 'ip-10-0-0-4.us-west-2.compute.internal:80'
    end

    it 'unlocks a job still held by the same lock' do
      job = locked_job('10.0.0.3', locked_at: 13.hours.ago)

      described_class.requeue_long_running_jobs([job])

      expect(job.reload).to have_attributes(locked_by: nil, locked_at: nil, attempts: 0)
    end
  end
end
