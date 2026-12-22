# frozen_string_literal: true

require "rails_helper"

# Project and gallery photos are served at the size they are shown: cards,
# headers and thumbnails use variants made from the upload, and a gallery's
# thumbnails still open the upload itself in the lightbox.
RSpec.describe "Photo sizes", type: :request,
  mutant_expression: [
    "UsersController*",
    "SearchController*",
    "ProjectProposalsController*",
    "ProficientProjectsController*",
    "VolunteerTasksController*",
    "LearningAreaController*",
  ] do
  include ContentSpecHelpers

  let(:viewer) { create(:user, :admin) }

  before { content_login!(viewer) }

  def page
    Nokogiri::HTML(response.body)
  end

  def background_url(element)
    element["style"][/url\('?([^')]+)'?\)/, 1]
  end

  # The box a WebP variant URL fits the picture in, and the blob it is made from.
  def variant_of(src)
    expect(src).to include("/rails/active_storage/representations/")
    parts = src.split("/")
    transformations = ActiveStorage::Variation.decode(parts[-2]).transformations
    expect(transformations).to include(format: "webp", loader: { n: -1 })
    [transformations[:resize_to_limit], parts[-3]]
  end

  # The served variant, read with all its frames.
  def fetch_variant(src)
    get src
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("image/webp")
    Vips::Image.new_from_buffer(response.body, "", n: -1)
  end

  def animated_gif(frames: 3, width: 600, height: 400)
    pages = Array.new(frames) { |i| (Vips::Image.black(width, height) + [i * 80, 0, 0]).cast(:uchar) }
    image = Vips::Image.arrayjoin(pages, across: 1).mutate do |m|
      m.set_type!(GObject::GINT_TYPE, "page-height", height)
      m.set_type!(Vips::ARRAY_INT_TYPE, "delay", [100] * frames)
    end
    { io: StringIO.new(image.write_to_buffer(".gif")), filename: "moving.gif", content_type: "image/gif" }
  end

  def blob_url?(src, blob)
    src.include?("/rails/active_storage/blobs/") && src.include?(blob.signed_id)
  end

  # Moving an attachment to another record and back rewrites its row (and its index entry) behind
  # the record's other attachments in the table, so a read without an explicit order returns it last.
  def move_attachment_behind_the_others(attachment)
    owner = attachment.record_id
    attachment.update_columns(record_id: owner + 1_000_000)
    attachment.update_columns(record_id: owner)
  end

  describe "repository cards",
    mutant_expression: [
      "UsersController#likes",
      "SearchController#equipment",
      "SearchController#category",
      "UsersController#show",
    ] do
    let(:repository) { create(:repository, title: "Card photo") }
    let(:blob) { repository.photos.first.image.blob }
    let(:card_size) { [900, 900] }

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

      card = page.css(".card").find { |found| found.at_css(".media-card-title a")&.text == "Card photo" }
      image = card.at_css("img")
      expect(variant_of(image["src"])).to eq([card_size, blob.signed_id])
      expect(image["loading"]).to eq("lazy")
    end
  end

  it "shows a joined proposal's photo at card size on the profile's joined projects tab" do
    proposal = create(:project_proposal, :with_repo_files, user: create(:user, :regular_user))
    ProjectJoin.create!(user: viewer, project_proposal: proposal)

    get user_path(viewer.username, show: "projects_assigned")

    src = background_url(page.at_css(".repository-container .repo-display-wrapper"))
    expect(variant_of(src)).to eq([[900, 900], proposal.photos.first.blob.signed_id])
  end

  it "shows a joined proposal's first uploaded photo on the profile's joined projects tab" do
    proposal = create(:project_proposal, user: create(:user, :regular_user))
    2.times { proposal.photos.attach(content_png_upload) }
    first = proposal.photos_attachments.order(:id).first
    move_attachment_behind_the_others(first)
    ProjectJoin.create!(user: viewer, project_proposal: proposal)

    get user_path(viewer.username, show: "projects_assigned")

    src = background_url(page.at_css(".repository-container .repo-display-wrapper"))
    expect(variant_of(src).last).to eq(first.blob.signed_id)
  end

  it "shows a proposal's photos in upload order in its carousel" do
    proposal = create(:project_proposal, user: viewer)
    2.times { proposal.photos.attach(content_png_upload) }
    attachments = proposal.photos_attachments.order(:id).to_a
    move_attachment_behind_the_others(attachments.first)

    get project_proposal_path(proposal)

    slides = page.css(".carousel-main-image").map { |img| variant_of(img["src"]).last }
    expect(slides).to eq(attachments.map { |attachment| attachment.blob.signed_id })
  end

  it "lists a proposal's stored photos in upload order on its edit form" do
    proposal = create(:project_proposal, user: viewer)
    2.times { proposal.photos.attach(content_png_upload) }
    attachments = proposal.photos_attachments.order(:id).to_a
    move_attachment_behind_the_others(attachments.first)

    get edit_project_proposal_path(proposal)

    previews = page.css(".file-upload-item-preview img").map { |img| img["src"] }
    expect(previews.size).to eq(2)
    previews.zip(attachments).each { |src, attachment| expect(blob_url?(src, attachment.blob)).to be(true) }
  end

  describe "proficient projects",
    mutant_expression: ["ProficientProjectsController#index", "ProficientProjectsController#show"] do
    let(:project) { create(:proficient_project) }
    let!(:photos) { create_list(:photo, 2, proficient_project: project) }
    let(:card_size) { [720, 540] }

    it "shows each project's photo at card size on the list" do
      get proficient_projects_path

      src = background_url(page.at_css(".projects-image"))
      expect(variant_of(src)).to eq([card_size, photos.first.image.blob.signed_id])
    end

    it "shows the gallery at its sizes and opens the upload from each thumbnail" do
      get proficient_project_path(project)

      main = page.at_css("#show-photo img")
      expect(variant_of(main["src"])).to eq([[1000, 500], photos.first.image.blob.signed_id])

      thumbnails = page.css("#photo-slide img")
      expect(thumbnails.size).to eq(2)
      thumbnails.zip(photos).each do |thumbnail, photo|
        expect(variant_of(thumbnail["src"])).to eq([[320, 320], photo.image.blob.signed_id])
        expect(blob_url?(thumbnail["data-src"], photo.image.blob)).to be(true)
        expect(thumbnail["loading"]).to eq("lazy")
      end
    end

    it "shows the first uploaded photo as the main one and the thumbnails in upload order" do
      move_row_behind_the_others(photos.first)

      get proficient_project_path(project)

      main = page.at_css("#show-photo img")
      expect(variant_of(main["src"]).last).to eq(photos.first.image.blob.signed_id)
      thumbnails = page.css("#photo-slide img").map { |thumbnail| variant_of(thumbnail["src"]).last }
      expect(thumbnails).to eq(photos.map { |photo| photo.image.blob.signed_id })
    end

    it "shows each project's first uploaded photo on the list" do
      move_row_behind_the_others(photos.first)

      get proficient_projects_path

      src = background_url(page.at_css(".projects-image"))
      expect(variant_of(src).last).to eq(photos.first.image.blob.signed_id)
    end

    # Moving a photo to another project and back rewrites its row (and its index entry) behind
    # the other photos in the table, so a read without an explicit order returns it last.
    def move_row_behind_the_others(photo)
      owner = photo.proficient_project_id
      photo.update_columns(proficient_project_id: create(:proficient_project).id)
      photo.update_columns(proficient_project_id: owner)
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
    expect(variant_of(main["src"])).to eq([[1000, 500], photo.image.blob.signed_id])
    thumbnail = page.at_css("#photo-slide img")
    expect(variant_of(thumbnail["src"])).to eq([[320, 320], photo.image.blob.signed_id])
    expect(blob_url?(thumbnail["data-src"], photo.image.blob)).to be(true)
    expect(thumbnail["loading"]).to eq("lazy")
  end

  describe "learning modules",
    mutant_expression: [
      "LearningAreaController#index",
      "LearningAreaController#show",
      "LearningAreaController#edit",
      "LearningAreaController#update",
    ] do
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
      expect(variant_of(image["src"])).to eq([[960, 640], blobs.first.signed_id])
    end

    it "shows the first uploaded photo on the module card, its header and first in its gallery" do
      attachments = learning_module.photos_attachments.order(:id).to_a
      move_attachment_behind_the_others(attachments.first)
      uploaded = attachments.map { |attachment| attachment.blob.signed_id }

      get learning_area_index_path
      expect(variant_of(page.at_css("img.learning-module-thumbnail")["src"]).last).to eq(uploaded.first)

      get learning_area_path(learning_module)
      expect(variant_of(page.at_css("img.card-img-top[alt='Photo module']")["src"]).last).to eq(uploaded.first)
      thumbnails = page.css("img[alt='#{I18n.t('common.names.gallery_photo')}']")
      expect(thumbnails.map { |img| variant_of(img["src"]).last }).to eq(uploaded)
    end

    def form_previews
      page.css("img[alt='#{I18n.t('common.names.existing_photo')}']").map { |img| img["src"] }
    end

    it "lists the stored photos in upload order on the edit form" do
      attachments = learning_module.photos_attachments.order(:id).to_a
      move_attachment_behind_the_others(attachments.first)

      get edit_learning_area_path(learning_module)

      expect(form_previews.size).to eq(2)
      form_previews.zip(attachments).each { |src, attachment| expect(blob_url?(src, attachment.blob)).to be(true) }
    end

    it "lists the stored photos in upload order, then the ones sent, when an edit is refused" do
      attachments = learning_module.photos_attachments.order(:id).to_a
      move_attachment_behind_the_others(attachments.first)
      added = ActiveStorage::Blob.create_and_upload!(io: File.open(content_png_upload.path), filename: "added.png",
                                                      content_type: "image/png")

      patch learning_area_path(learning_module), params: {
        learning_module: { title: "", photos: attachments.map { |a| a.blob.signed_id } + [added.signed_id] }
      }

      expect(response).to have_http_status(:unprocessable_content)
      expected = attachments.map(&:blob) + [added]
      expect(form_previews.size).to eq(3)
      form_previews.zip(expected).each { |src, blob| expect(blob_url?(src, blob)).to be(true) }
    end

    it "shows the module's header photo at card size and its gallery as thumbnails" do
      get learning_area_path(learning_module)

      header = page.at_css("img.card-img-top[alt='Photo module']")
      expect(variant_of(header["src"])).to eq([[960, 640], blobs.first.signed_id])
      thumbnails = page.css("img[alt='#{I18n.t('common.names.gallery_photo')}']")
      expect(thumbnails.map { |img| variant_of(img["src"]) })
        .to eq(blobs.map { |blob| [[320, 320], blob.signed_id] })
    end
  end

  describe "picture types", mutant_expression: ["ProficientProjectsController#show", "LearningAreaController#index"] do
    let(:project) { create(:proficient_project) }

    it "serves a gallery thumbnail as WebP within its box, keeping the picture's shape" do
      create(:photo, proficient_project: project)

      get proficient_project_path(project)
      image = fetch_variant(page.at_css("#photo-slide img")["src"])

      expect([image.width, image.height]).to eq([320, 231])
    end

    it "keeps an animated GIF animated in its WebP variant" do
      create(:photo, proficient_project: project, image: animated_gif)

      get proficient_project_path(project)
      image = fetch_variant(page.at_css("#photo-slide img")["src"])

      expect(image.get("n-pages")).to eq(3)
      expect([image.width, image.get("page-height")]).to eq([320, 213])
    end

    it "resizes a WebP upload" do
      webp = Vips::Image.black(1600, 800).write_to_buffer(".webp")
      learning_module = create(:learning_module)
      learning_module.photos.attach(io: StringIO.new(webp), filename: "wide.webp", content_type: "image/webp")

      get learning_area_index_path
      image = fetch_variant(page.at_css("img.learning-module-thumbnail")["src"])

      expect([image.width, image.height]).to eq([960, 480])
    end

    it "serves a HEIC photo attached before uploads were checked, which is not resized, as uploaded" do
      learning_module = create(:learning_module)
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("heic bytes"), filename: "phone.heic",
                                                    content_type: "image/heic", identify: false)
      ActiveStorage::Attachment.create!(record: learning_module, name: "photos", blob: blob)

      get learning_area_index_path

      src = page.at_css("img.learning-module-thumbnail")["src"]
      expect(blob_url?(src, learning_module.photos.first.blob)).to be(true)
    end
  end

  it "serves an icon file, which is not resized, as uploaded" do
    photo = create(:photo, proficient_project: create(:proficient_project))
    photo.image.blob.update!(content_type: "image/x-icon")

    get proficient_projects_path

    expect(blob_url?(background_url(page.at_css(".projects-image")), photo.image.blob)).to be(true)
  end
end
