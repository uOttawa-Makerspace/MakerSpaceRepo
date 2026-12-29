# frozen_string_literal: true

require "rails_helper"

# The files of a hidden (deleted) repository on the stock Active Storage routes: everyone gets 404 except a
# signed-in admin (as themselves, not while previewing another role), who is served the file with a cache
# header that keeps it out of shared caches. A visible repository's file is served and cached publicly as before.
RSpec.describe "Hidden repository files on the Active Storage routes", type: :request,
  mutant_expression: "StockFileGuard*" do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let(:admin) { create(:user, :admin) }
  let(:repository) { create(:repository, owner: owner, users: [owner]) }
  let(:repo_file) { create(:repo_file, repository: repository) }
  let(:attachment) { repo_file.file.attachment }

  before { ActiveStorage::Current.url_options = { protocol: "http://", host: "www.example.com" } }

  def stock_paths
    {
      "proxy" => rails_storage_proxy_path(attachment),
      "redirect" => rails_storage_redirect_path(attachment),
      "short blob url" => "/rails/active_storage/blobs/#{attachment.blob.signed_id}/#{attachment.filename}",
      "disk" => URI(attachment.blob.url(expires_in: 5.minutes)).path
    }
  end

  def hide_repository!
    repository.hide!(by: owner)
  end

  def each_path
    stock_paths.each do |name, path|
      get path
      yield name
    end
  end

  def expect_refused
    each_path do |name|
      expect(response).to have_http_status(:not_found), "#{name}: #{response.status}"
      expect(response.body).to be_empty
    end
  end

  context "when the repository is visible" do
    it "serves the file to a guest and caches the proxied copy publicly" do
      get rails_storage_proxy_path(attachment)

      expect(response).to have_http_status(:ok)
      expect(response.body).to eq(attachment.download)
      expect(response.headers["Cache-Control"]).to include("public")
      expect(response.headers["Cache-Control"]).not_to include("no-store")
    end
  end

  context "when the repository is hidden" do
    before { hide_repository! }

    it "answers 404 to a guest on every stock route" do
      expect_refused
    end

    it "answers 404 to a regular user, the repository's owner included" do
      content_login!(owner)
      expect_refused
      content_login!(create(:user, :regular_user))
      expect_refused
    end

    it "answers 404 to a staff member" do
      content_login!(create(:user, :staff))
      expect_refused
    end

    it "answers 404 to an admin whose session was ended by a password change since sign-in" do
      content_login!(admin)
      admin.update_columns(token_version: admin.token_version + 1)
      expect_refused
    end

    it "serves the file to an admin on every stock route" do
      content_login!(admin)
      each_path do |name|
        if %w[proxy disk].include?(name)
          expect(response).to have_http_status(:ok), "#{name}: #{response.status}"
          expect(response.body).to eq(attachment.download), name
        else
          expect(response).to have_http_status(:found), "#{name}: #{response.status}"
          expect(response.location).to match(%r{\Ahttp://www\.example\.com/rails/active_storage/disk/}), name
        end
      end
    end

    it "gives an admin the proxied file with a private, no-store cache header" do
      content_login!(admin)
      get rails_storage_proxy_path(attachment)

      expect(response).to have_http_status(:ok)
      expect(response.body).to eq(attachment.download)
      cache_control = response.headers["Cache-Control"].split(/,\s*/)
      expect(cache_control).to include("private", "no-store")
      expect(cache_control).not_to include("public")
    end

    it "answers 404 to an admin previewing the site as a regular user" do
      content_login!(admin)
      post role_preview_path, params: { role: "regular_user" }
      expect_refused
    end

    it "serves an admin again once the preview ends" do
      content_login!(admin)
      post role_preview_path, params: { role: "regular_user" }
      delete role_preview_path
      get rails_storage_proxy_path(attachment)
      expect(response).to have_http_status(:ok)
    end

    it "answers 404 for a signed id that names no file" do
      content_login!(admin)
      get "/rails/active_storage/blobs/proxy/#{ActiveStorage.verifier.generate(0, purpose: :blob_id)}/x.pdf"
      expect(response).to have_http_status(:not_found)
    end
  end

  context "when the disk route is given a key that was not signed by the app" do
    it "answers 404 to a guest and to an admin, and does not fail" do
      get "/rails/active_storage/disk/not-a-signed-key/#{attachment.filename}"
      expect(response).to have_http_status(:not_found)

      content_login!(admin)
      get "/rails/active_storage/disk/not-a-signed-key/#{attachment.filename}"
      expect(response).to have_http_status(:not_found)
    end
  end

  context "when the file also belongs to a visible repository" do
    it "serves the file to a guest" do
      hide_repository!
      other = create(:repository, owner: owner, users: [owner])
      other_file = other.repo_files.create!(file: attachment.blob)

      get rails_storage_proxy_path(other_file.file.attachment)
      expect(response).to have_http_status(:ok)
    end
  end
end
