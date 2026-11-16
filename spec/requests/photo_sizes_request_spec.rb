# frozen_string_literal: true

require "rails_helper"

# Project and gallery photos are served at the size they are shown: cards,
# headers and thumbnails use variants made from the upload, and a gallery's
# thumbnails still open the upload itself in the lightbox.
RSpec.describe "Photo sizes", type: :request do
  include ContentSpecHelpers

  let(:viewer) { create(:user, :admin) }

  before { content_login!(viewer) }

  def page
    Nokogiri::HTML(response.body)
  end

  def background_url(element)
    element["style"][/url\('?([^')]+)'?\)/, 1]
  end

  # The resize an Active Storage representation URL asks for, and the blob it is made from.
  def variant_of(src)
    expect(src).to include("/rails/active_storage/representations/")
    parts = src.split("/")
    [ActiveStorage::Variation.decode(parts[-2]).transformations.except(:format), parts[-3]]
  end

  def blob_url?(src, blob)
    src.include?("/rails/active_storage/blobs/") && src.include?(blob.signed_id)
  end

  describe "repository cards" do
    let(:repository) { create(:repository, title: "Card photo") }
    let(:blob) { repository.photos.first.image.blob }
    let(:card_size) { { resize_to_fill: [450, 450] } }

    it "shows a liked repository's photo at card size on the likes page" do
      Like.create!(user: viewer, repository: repository)

      get likes_user_path(viewer.username)

      src = background_url(page.at_css("#repositories-container .repo-display-wrapper"))
      expect(variant_of(src)).to eq([card_size, blob.signed_id])
    end

    it "shows an equipment page's repositories at card size" do
      create(:equipment, repository: repository, name: "laser cutter")

      get equipment_path(slug: "laser-cutter")

      src = background_url(page.at_css("#repositories-container .repo-display-wrapper"))
      expect(variant_of(src)).to eq([card_size, blob.signed_id])
    end

    it "shows a category page's repositories at card size" do
      repository.update!(category: "Wearables")

      get category_path(slug: "wearable")

      src = background_url(page.at_css("#repositories-container .repo-display-wrapper"))
      expect(variant_of(src)).to eq([card_size, blob.signed_id])
    end

    it "loads the profile's repository card photos lazily at card size" do
      repository.users << viewer

      get user_path(viewer.username)

      image = page.at_css(".card img[alt='Card photo']")
      expect(variant_of(image["src"])).to eq([card_size, blob.signed_id])
      expect(image["loading"]).to eq("lazy")
    end
  end

  it "shows a joined proposal's photo at card size on the profile's joined projects tab" do
    proposal = create(:project_proposal, :with_repo_files, user: create(:user, :regular_user))
    ProjectJoin.create!(user: viewer, project_proposal: proposal)

    get user_path(viewer.username, show: "projects_assigned")

    src = background_url(page.at_css(".repository-container .repo-display-wrapper"))
    expect(variant_of(src)).to eq([{ resize_to_fill: [450, 450] }, proposal.photos.first.blob.signed_id])
  end

  describe "proficient projects" do
    let(:project) { create(:proficient_project) }
    let!(:photos) { create_list(:photo, 2, proficient_project: project) }
    let(:card_size) { { resize_to_limit: [720, 540] } }

    it "shows each project's photo at card size on the list" do
      get proficient_projects_path

      src = background_url(page.at_css(".projects-image"))
      expect(variant_of(src)).to eq([card_size, photos.first.image.blob.signed_id])
    end

    it "shows the gallery at its sizes and opens the upload from each thumbnail" do
      get proficient_project_path(project)

      main = page.at_css("#show-photo img")
      expect(variant_of(main["src"])).to eq([{ resize_to_limit: [1000, 500] }, photos.first.image.blob.signed_id])

      thumbnails = page.css("#photo-slide img")
      expect(thumbnails.size).to eq(2)
      thumbnails.zip(photos).each do |thumbnail, photo|
        expect(variant_of(thumbnail["src"])).to eq([{ resize_to_fill: [160, 160] }, photo.image.blob.signed_id])
        expect(blob_url?(thumbnail["data-src"], photo.image.blob)).to be(true)
        expect(thumbnail["loading"]).to eq("lazy")
      end
    end

    it "shows required and following projects at card size" do
      required = create(:proficient_project)
      required_photo = create(:photo, proficient_project: required)
      create(:project_requirement, proficient_project: project, required_project: required)

      get proficient_project_path(project)
      src = background_url(page.at_css(".card-image.projects-image"))
      expect(variant_of(src)).to eq([card_size, required_photo.image.blob.signed_id])

      get proficient_project_path(required)
      src = background_url(page.at_css(".card-image.projects-image"))
      expect(variant_of(src)).to eq([card_size, photos.first.image.blob.signed_id])
    end
  end

  it "shows a volunteer task's gallery at its sizes and opens the upload from each thumbnail" do
    task = create(:volunteer_task, space: create(:space))
    photo = create(:photo, volunteer_task: task)

    get volunteer_task_path(task)

    main = page.at_css("#show-photo img")
    expect(variant_of(main["src"])).to eq([{ resize_to_limit: [1000, 500] }, photo.image.blob.signed_id])
    thumbnail = page.at_css("#photo-slide img")
    expect(variant_of(thumbnail["src"])).to eq([{ resize_to_fill: [160, 160] }, photo.image.blob.signed_id])
    expect(blob_url?(thumbnail["data-src"], photo.image.blob)).to be(true)
    expect(thumbnail["loading"]).to eq("lazy")
  end

  describe "learning modules" do
    let(:learning_module) do
      create(:learning_module, title: "Photo module").tap do |lm|
        2.times { lm.photos.attach(content_png_upload) }
      end
    end
    let(:blobs) { learning_module.photos.map(&:blob) }

    it "shows the module card's photo at card size" do
      learning_module

      get learning_area_index_path

      image = page.at_css("img.learning-module-thumbnail")
      expect(variant_of(image["src"])).to eq([{ resize_to_limit: [960, 640] }, blobs.first.signed_id])
    end

    it "shows the module's header photo at card size and its gallery as thumbnails" do
      get learning_area_path(learning_module)

      header = page.at_css("img.card-img-top[alt='Photo module']")
      expect(variant_of(header["src"])).to eq([{ resize_to_limit: [960, 640] }, blobs.first.signed_id])
      thumbnails = page.css("img[alt='#{I18n.t('common.names.gallery_photo')}']")
      expect(thumbnails.map { |img| variant_of(img["src"]) })
        .to eq(blobs.map { |blob| [{ resize_to_fill: [160, 160] }, blob.signed_id] })
    end
  end

  it "serves an icon file, which cannot be resized, as uploaded" do
    photo = create(:photo, proficient_project: create(:proficient_project))
    photo.image.blob.update!(content_type: "image/x-icon")

    get proficient_projects_path

    expect(blob_url?(background_url(page.at_css(".projects-image")), photo.image.blob)).to be(true)
  end
end
