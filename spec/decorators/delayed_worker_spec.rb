# The decorator wraps inst-jobs' Worker#perform, which the test app's delayed_job 4 lacks.
unless Delayed::Worker.method_defined?(:perform)
  Delayed::Worker.class_eval { def perform(_job); 1; end }
end
load File.expand_path('../../app/decorators/lib/delayed/worker.rb', __dir__)

describe Delayed::Worker do
  let(:hostname) { 'ip-10-0-0-1.us-west-2.compute.internal' }
  let(:worker) { described_class.new }

  def lock_job_for(name)
    Delayed::Job.create!(handler: '--- {}', run_at: 1.minute.ago, locked_by: name, locked_at: Time.now)
  end

  before do
    stub_const('ENV', ENV.to_h.merge('ECS_AGENT_URI' => 'http://169.254.170.2/api/task'))
    allow(Socket).to receive(:gethostname).and_return(hostname)
    allow(worker).to receive(:send_task_protection_to_ecs)
    allow(worker).to receive(:debounced_task_protection_deactivation)
  end

  it 'turns protection on for every first job, even after this process turned it on before' do
    2.times { worker.perform(double('job')) }

    expect(worker).to have_received(:send_task_protection_to_ecs).with(true).twice
  end

  describe '#deactivate_task_protection_unless_jobs_running' do
    it 'turns protection off when no worker in this task holds a job' do
      lock_job_for('ip-10-0-0-2.us-west-2.compute.internal:80')

      worker.deactivate_task_protection_unless_jobs_running

      expect(worker).to have_received(:send_task_protection_to_ecs).with(false)
    end

    it "keeps protection on while another worker process in this task holds a job" do
      lock_job_for("#{hostname}:80")

      worker.deactivate_task_protection_unless_jobs_running

      expect(worker).not_to have_received(:send_task_protection_to_ecs)
    end

    it 'ignores jobs prefetched for this task, which a stop unlocks' do
      lock_job_for("prefetch:#{hostname}:80")

      worker.deactivate_task_protection_unless_jobs_running

      expect(worker).to have_received(:send_task_protection_to_ecs).with(false)
    end
  end
end
