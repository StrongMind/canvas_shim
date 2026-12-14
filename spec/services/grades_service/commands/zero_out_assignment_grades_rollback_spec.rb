describe GradesService::Commands::ZeroOutAssignmentGradesRollback do
  subject { described_class.new }

  let(:user) { double('user', id: 1) }
  let(:assignment) { double('assignment') }
  let(:account_admin) { double('account_admin') }
  let(:submission) { double('submission', user: user, assignment: assignment, score: 0, id: 1) }

  before do
    allow(subject).to receive(:load_audit)
    allow(CSV).to receive(:foreach).and_yield([1, 30])
    allow(Submission).to receive(:find).and_return(submission)
    allow(GradesService::Account).to receive(:account_admin).and_return(account_admin)
  end

  describe '#call' do
    it 'grades the student' do
      expect(assignment).to receive(:grade_student).with(user, grader: account_admin, score: 30)
      subject.call!
    end
  end
end

describe GradesService::Commands::ZeroOutAssignmentGradesRollback, '#load_audit' do
  include_context 'aws_credentials_env'

  subject { described_class.new }

  let(:s3) { double('s3', get_object: nil) }

  before do
    allow(File).to receive(:open).with('/tmp/zero_grader_rollback.csv', 'w').and_yield(double('file'))
  end

  it 'uses explicit credentials when the access keys are set' do
    with_aws_keys
    expect(Aws::S3::Client).to receive(:new).with(credentials: explicit_credentials).and_return(s3)
    subject.send(:load_audit, log_file: 'audit.csv')
  end

  it 'passes no credentials when the access keys are unset' do
    without_aws_keys
    expect(Aws::S3::Client).to receive(:new).with({}).and_return(s3)
    subject.send(:load_audit, log_file: 'audit.csv')
  end
end
