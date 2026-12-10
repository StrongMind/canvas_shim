describe MonitoringService do
  describe '.reschedule_jobs_from_dead_workers' do
    let(:connection) { Delayed::Job.connection }
    let(:own_ip) { '10.0.0.1' }
    let(:live_ip) { '10.0.0.2' }
    let(:dead_ip) { '10.0.0.3' }
    let(:client_ip_seen_by_database) { own_ip }

    def locked_job(ip, locked_at: 10.minutes.ago)
      Delayed::Job.create!(handler: '--- {}', run_at: 1.hour.ago,
                           locked_by: "ip-#{ip.tr('.', '-')}.us-west-2.compute.internal:76", locked_at: locked_at)
    end

    before do
      allow(Socket).to receive(:gethostname).and_return("ip-#{own_ip.tr('.', '-')}.us-west-2.compute.internal")
      allow(connection).to receive(:select_value).and_call_original
      allow(connection).to receive(:select_value).with(/inet_client_addr/).and_return(client_ip_seen_by_database)
      allow(connection).to receive(:select_values).and_call_original
      allow(connection).to receive(:select_values).with(/pg_stat_activity/).and_return([own_ip, live_ip])
    end

    it 'unlocks a job whose worker host has no database connection and counts the attempt' do
      job = locked_job(dead_ip)

      described_class.reschedule_jobs_from_dead_workers

      expect(job.reload).to have_attributes(locked_by: nil, locked_at: nil, attempts: 1)
    end

    it 'fails a job instead of retrying it when this was its last allowed attempt' do
      job = locked_job(dead_ip)
      job.update_columns(attempts: 4, max_attempts: 5)

      described_class.reschedule_jobs_from_dead_workers

      expect(job.reload.failed_at).to be_present
      expect(job.attempts).to eq 4
    end

    it 'leaves jobs locked by a worker host that is still connected' do
      job = locked_job(live_ip)

      expect { described_class.reschedule_jobs_from_dead_workers }.not_to(change { job.reload.locked_by })
    end

    it 'leaves jobs locked within the last five minutes' do
      job = locked_job(dead_ip, locked_at: 1.minute.ago)

      expect { described_class.reschedule_jobs_from_dead_workers }.not_to(change { job.reload.locked_by })
    end

    it 'leaves prefetched jobs to inst-jobs' do
      job = locked_job(dead_ip)
      job.update_columns(locked_by: "prefetch:#{job.locked_by}")

      expect { described_class.reschedule_jobs_from_dead_workers }.not_to(change { job.reload.locked_by })
    end

    context 'when connections go through a proxy' do
      let(:client_ip_seen_by_database) { '10.9.9.9' }

      it 'unlocks nothing, because no worker host is visible to the database' do
        job = locked_job(dead_ip)

        expect { described_class.reschedule_jobs_from_dead_workers }.not_to(change { job.reload.locked_by })
      end
    end
  end
end
