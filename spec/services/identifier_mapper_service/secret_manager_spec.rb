describe IdentifierMapperService::SecretManager do
  include_context 'aws_credentials_env'

  describe '.get_secret' do
    before do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('IDENTITY_MAPPER_SERVICE_TOKEN').and_return('token')
    end

    it 'configures explicit credentials when the access keys are set' do
      with_aws_keys
      expect(Aws.config).to receive(:update).with(region: ENV['AWS_REGION'], credentials: explicit_credentials)
      described_class.get_secret
    end

    it 'configures no credentials when the access keys are unset' do
      without_aws_keys
      expect(Aws.config).to receive(:update).with(region: ENV['AWS_REGION'])
      described_class.get_secret
    end
  end
end
