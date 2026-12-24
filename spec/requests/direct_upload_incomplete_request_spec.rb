# frozen_string_literal: true

require "rails_helper"

# The browser announces a direct upload with the file's name, size and checksum. An announcement that lacks one is
# refused as unusable, with no blob row made.
RSpec.describe "Incomplete direct uploads", type: :request, mutant_expression: "DirectUploadAuthentication*" do
  include ContentSpecHelpers

  let(:announcement) { { filename: "a.txt", byte_size: 5, checksum: Digest::MD5.base64digest("hello"), content_type: "text/plain" } }

  before { content_login!(create(:user, :regular_user)) }

  def announce(blob) = post(rails_direct_uploads_path, params: { blob: blob }, as: :json)

  it "accepts an announcement with a name, a size and a checksum" do
    expect { announce(announcement) }.to change(ActiveStorage::Blob, :count).by(1)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("signed_id", "direct_upload")
  end

  %i[filename byte_size checksum].each do |key|
    it "refuses one without its #{key}, left out or null" do
      expect do
        [announcement.except(key), announcement.merge(key => nil)].each do |blob|
          announce(blob)
          expect(response).to have_http_status(:unprocessable_content)
        end
      end.not_to change(ActiveStorage::Blob, :count)
    end
  end

  it "refuses an announcement that is not a set of fields" do
    ["filename byte_size checksum", %w[filename byte_size checksum]].each do |blob|
      expect { announce(blob) }.not_to change(ActiveStorage::Blob, :count)
      expect(response).to have_http_status(:unprocessable_content), blob.inspect
    end
  end

  it "answers a request that announces nothing as a bad request" do
    [{}, { blob: {} }].each do |params|
      post rails_direct_uploads_path, params: params, as: :json
      expect(response).to have_http_status(:bad_request), params.inspect
    end
  end
end
