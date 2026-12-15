require 'aws-sdk-s3'
class CanvasShimAssetUploader < Canvas::Cdn::S3Uploader
  BUCKET_NAME = ENV['ASSET_OBJECT_STORE'] || ''
  REGION = ENV['AWS_REGION'] || 'us-west-2'

  def initialize(folder='dist')
    require 'aws-sdk-s3'
    @folder = folder
    @s3 = Aws::S3::Resource.new(
      region: REGION,
      **AwsCredentials.options
    )
    @bucket = @s3.bucket(BUCKET_NAME)
    @mutex = Mutex.new
  end
end
