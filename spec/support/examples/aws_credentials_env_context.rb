RSpec.shared_context "aws_credentials_env" do
  let(:explicit_credentials) do
    an_object_having_attributes(access_key_id: 'test-key-id', secret_access_key: 'test-secret')
  end

  around do |example|
    original_env = ENV.to_h.slice('S3_ACCESS_KEY_ID', 'S3_ACCESS_KEY')
    original_aws_config = Aws.config.dup
    begin
      example.run
    ensure
      ENV.delete('S3_ACCESS_KEY_ID')
      ENV.delete('S3_ACCESS_KEY')
      ENV.update(original_env)
      Aws.config = original_aws_config
    end
  end

  def with_aws_keys
    ENV['S3_ACCESS_KEY_ID'] = 'test-key-id'
    ENV['S3_ACCESS_KEY'] = 'test-secret'
  end

  def without_aws_keys
    ENV.delete('S3_ACCESS_KEY_ID')
    ENV.delete('S3_ACCESS_KEY')
  end
end
