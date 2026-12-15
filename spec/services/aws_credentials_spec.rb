describe AwsCredentials do
  include_context 'aws_credentials_env'

  describe '.options' do
    it 'returns explicit credentials when both keys are set' do
      with_aws_keys
      expect(described_class.options).to match(credentials: explicit_credentials)
    end

    it 'returns no credentials when both keys are unset' do
      without_aws_keys
      expect(described_class.options).to eq({})
    end

    it 'returns no credentials when the keys are empty strings' do
      ENV['S3_ACCESS_KEY_ID'] = ''
      ENV['S3_ACCESS_KEY'] = ''
      expect(described_class.options).to eq({})
    end

    it 'returns no credentials when only the key id is set' do
      without_aws_keys
      ENV['S3_ACCESS_KEY_ID'] = 'test-key-id'
      expect(described_class.options).to eq({})
    end

    it 'returns no credentials when only the secret is set' do
      without_aws_keys
      ENV['S3_ACCESS_KEY'] = 'test-secret'
      expect(described_class.options).to eq({})
    end
  end
end
