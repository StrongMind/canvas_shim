# Interface for Canvas::Cdn::S3Uploader
module Canvas
  module Cdn
    def self.config
    end

    class S3Uploader
      def upload!
      end
    end
  end
end

describe CanvasShimAssetUploader do
  let(:instance) { Canvas::Cdn::S3Uploader.new }
  before do
    allow(Canvas::Cdn::S3Uploader).to receive(:new).and_return( instance )
  end

  subject do
    described_class.new
  end

  it 'calls the canvas upload method' do
    expect(instance).to receive(:upload!)
    subject.upload!
  end
end

describe CanvasShimAssetUploader, '#initialize' do
  include_context 'aws_credentials_env'

  let(:s3) { double('s3', bucket: double('bucket')) }

  it 'uses explicit credentials when the access keys are set' do
    with_aws_keys
    expect(Aws::S3::Resource).to receive(:new)
      .with(region: CanvasShimAssetUploader::REGION, credentials: explicit_credentials).and_return(s3)
    described_class.new
  end

  it 'passes no credentials when the access keys are unset' do
    without_aws_keys
    expect(Aws::S3::Resource).to receive(:new).with(region: CanvasShimAssetUploader::REGION).and_return(s3)
    described_class.new
  end
end
