# frozen_string_literal: true

require "rails_helper"

# Editing a repository's attachments: a project file removed with _destroy on
# update, and the order the photos are submitted in.
RSpec.describe "Repository attachments on update", type: :request do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: owner, title: "Laser Lamp", users: [owner]) }

  def named_png(name)
    Rack::Test::UploadedFile.new(
      Rails.root.join("spec/support/assets/avatar.png"), "image/png", original_filename: name
    )
  end

  def named_pdf(name)
    Rack::Test::UploadedFile.new(
      Rails.root.join("spec/support/assets/RepoFile1.pdf"), "application/pdf", original_filename: name
    )
  end

  def update_repo(attributes)
    patch repository_path(owner.username, repo.slug), params: { repository: attributes }
  end

  def shown_photo_names
    Nokogiri::HTML(response.body).css("#carousel-thumbnails img").map { |img| img["src"][%r{([^/]+\.png)}, 1] }
  end

  before { content_login!(owner) }

  # Saving a repository that holds two or more project files loads each file's attachment with its own
  # query (an N+1 that Bullet reports), so these examples run with Bullet off.
  describe "removing a project file", skip_bullet: true do
    let!(:kept) { repo.repo_files.create!(file: named_pdf("kept.pdf")) }
    let!(:removed) { repo.repo_files.create!(file: named_pdf("removed.pdf")) }

    it "deletes only the file marked with _destroy" do
      update_repo(repo_files_attributes: { "0" => { id: removed.id, _destroy: "1" } })
      expect(response).to have_http_status(:found)
      expect(RepoFile.exists?(removed.id)).to be(false)
      expect(RepoFile.exists?(kept.id)).to be(true)
      expect(repo.reload.repo_files.map { |f| f.file.filename.to_s }).to eq(["kept.pdf"])

      get repository_path(owner.username, repo.reload.slug)
      expect(response.body).to include("kept.pdf")
      expect(response.body).not_to include("removed.pdf")
    end

    it "keeps every file when none is marked" do
      update_repo(title: "Laser Lamp Two")
      expect(repo.reload.repo_files.count).to eq(2)
    end

    it "drops the removed file from the downloadable zip" do
      update_repo(repo_files_attributes: { "0" => { id: removed.id, _destroy: "1" } })
      get download_files_repositories_path(owner.username, repo.reload.id)
      names = Zip::File.open_buffer(StringIO.new(response.body)).map(&:name)
      expect(names).to eq(["kept.pdf"])
    end
  end

  describe "photo order" do
    it "stores the submitted positions and shows the photos in that order" do
      update_repo(
        photos_attributes: {
          "0" => { image: named_png("third.png"), position: 2 },
          "1" => { image: named_png("first.png"), position: 0 },
          "2" => { image: named_png("second.png"), position: 1 }
        }
      )
      expect(response).to have_http_status(:found)
      names = repo.reload.photos.map { |p| [p.position, p.image.filename.to_s] }
      expect(names.last(3)).to eq([[0, "first.png"], [1, "second.png"], [2, "third.png"]])

      get repository_path(owner.username, repo.slug)
      expect(shown_photo_names.last(3)).to eq(%w[first.png second.png third.png])
    end

    it "reorders photos already stored when new positions are submitted" do
      a = repo.photos.first
      b = repo.photos.create!(image: named_png("b.png"), position: 1)
      a.update_columns(position: 0)
      update_repo(photos_attributes: { "0" => { id: a.id, position: 5 }, "1" => { id: b.id, position: 0 } })
      expect(repo.reload.photos.map(&:id)).to eq([b.id, a.id])
    end
  end
end
