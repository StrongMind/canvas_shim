# Explicit AWS keys are used only when both env vars are set. Otherwise no
# credentials are passed, so the SDK default chain (e.g. the ECS task role) applies.
module AwsCredentials
  def self.options
    id = ENV['S3_ACCESS_KEY_ID']
    secret = ENV['S3_ACCESS_KEY']
    return {} if id.to_s.empty? || secret.to_s.empty?

    { credentials: Aws::Credentials.new(id, secret) }
  end
end
