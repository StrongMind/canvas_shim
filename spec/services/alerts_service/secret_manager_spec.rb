describe AlertsService::SecretManager do
  include_context 'aws_credentials_env'

  describe '.get_secret' do
    let(:secret_response) { double('secret_response', secret_string: '{"API_KEY":"key"}') }

    before do
      described_class.instance_variable_set(:@client, nil)
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('ALERT_SERVICE_API_KEY').and_return(nil)
      allow(Aws::SecretsManager::Client).to receive(:new)
        .and_return(double('secrets_client', get_secret_value: secret_response))
    end

    after { described_class.instance_variable_set(:@client, nil) }

    it 'builds the Secrets Manager client once and reuses it' do
      described_class.get_secret
      described_class.get_secret
      expect(Aws::SecretsManager::Client).to have_received(:new).once
    end

    it 'configures explicit credentials when the access keys are set' do
      with_aws_keys
      expect(Aws.config).to receive(:update).with(region: ENV['AWS_REGION'], credentials: explicit_credentials)
      expect(described_class.get_secret).to eq('API_KEY' => 'key')
    end

    it 'configures no credentials when the access keys are unset' do
      without_aws_keys
      expect(Aws.config).to receive(:update).with(region: ENV['AWS_REGION'])
      expect(described_class.get_secret).to eq('API_KEY' => 'key')
    end
  end
end
