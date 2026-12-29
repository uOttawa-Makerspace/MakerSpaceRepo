# frozen_string_literal: true

require "rails_helper"

# The cap on the declared size of a direct upload: how each kind of value is answered, before any blob row or signed URL
# exists. Who may upload at all is in videos_request_spec.rb and role_preview_request_spec.rb.
RSpec.describe "Direct upload size cap", type: :request, mutant_expression: "DirectUploadAuthentication*" do
  include ContentSpecHelpers

  let(:uploader) { create(:user, :volunteer_with_dev_program) }
  let(:blob) do
    { filename: "x.bin", content_type: "application/octet-stream", byte_size: 4,
      checksum: OpenSSL::Digest::MD5.base64digest("abcd") }
  end

  before { content_login!(uploader) }

  def upload(overrides)
    post rails_direct_uploads_path, params: { blob: blob.merge(overrides) }, as: :json
  end

  it "accepts the largest size allowed and the smallest" do
    [DirectUploadAuthentication::MAX_BYTE_SIZE, 0, 1].each do |size|
      expect { upload(byte_size: size) }.to change(ActiveStorage::Blob, :count).by(1)
      expect(response).to have_http_status(:ok)
    end
  end

  it "refuses one byte over with 413 and an empty body" do
    too_big = DirectUploadAuthentication::MAX_BYTE_SIZE + 1
    expect { upload(byte_size: too_big) }.not_to change(ActiveStorage::Blob, :count)
    expect(response).to have_http_status(:content_too_large)
    expect(response.body).to be_empty
  end

  it "refuses a size that is not a plain decimal integer with 422 and an empty body" do
    ["5000000000.0", "5e9", "abc", "a", "1a", "0x10", "", " ", "0b1", "0o7"].each do |bad|
      expect { upload(byte_size: bad) }.not_to change(ActiveStorage::Blob, :count)
      expect(response).to have_http_status(:unprocessable_content), bad.inspect
      expect(response.body).to be_empty, bad.inspect
    end
  end

  it "reads a size sent as a decimal string like a number, spaces around it allowed" do
    expect { upload(byte_size: "4") }.to change(ActiveStorage::Blob, :count).by(1)
    expect { upload(byte_size: " 5000000000") }.not_to change(ActiveStorage::Blob, :count)
    expect(response).to have_http_status(:content_too_large)
  end

  it "leaves a request without a blob to the stock controller too" do
    post rails_direct_uploads_path, params: { other: 1 }, as: :json
    expect(response).to have_http_status(:bad_request)
  end
end
