module SettingsService
  class RepositoryBase
    include Singleton

    def initialize
      raise "missing settings table prefix!" if SettingsService.settings_table_prefix.nil?
      Aws.config.update(
        region: ENV['AWS_REGION'],
        **AwsCredentials.options
      )
    end

    class << self
      extend Forwardable
      def_delegators :instance, :create_table, :get, :put
    end

    def create_table(name:)
      begin
        dynamodb.create_table(table_params(name)).successful?
        dynamodb.wait_until(:table_exists, {table_name: name})
      rescue
      end
    end

    def dynamodb
      @dynamodb ||= Rails.env.development? ? Aws::DynamoDB::Client.new(:endpoint => ENV['DYNAMODB_ENDPOINT']) : Aws::DynamoDB::Client.new
    end
  end
end
