describe SettingsService::RepositoryBase do
  subject {
    described_class.instance
  }

  context '#dynamodb' do
    it 'is an instance method not a class method' do
      allow(Aws::DynamoDB::Client).to receive(:new).and_return(instance_double(Aws::DynamoDB::Client))

      expect {
        subject.dynamodb
      }.to_not raise_error

      expect {
        SettingsService::RepositoryBase.dynamodb
      }.to raise_error(NoMethodError)
    end
  end

  context 'AWS credentials' do
    include_context 'aws_credentials_env'

    before { Singleton.__init__(described_class) }
    after { Singleton.__init__(described_class) }

    it 'configures explicit credentials when the access keys are set' do
      with_aws_keys
      expect(Aws.config).to receive(:update).with(region: ENV['AWS_REGION'], credentials: explicit_credentials)
      described_class.instance
    end

    it 'configures no credentials when the access keys are unset' do
      without_aws_keys
      expect(Aws.config).to receive(:update).with(region: ENV['AWS_REGION'])
      described_class.instance
    end
  end
end
