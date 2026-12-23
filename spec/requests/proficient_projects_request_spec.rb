# frozen_string_literal: true

require "rails_helper"

# Chunk 16: ProficientProjectsController (HTTP contract, role matrix).
# (Sessions/certification were chunk 14; badge/order-item pieces chunks 8/12.)
#
# Inherited gate: DevelopmentProgramsController#grant_access = signed_in (no
# Development Program membership is required). Then per action:
#   admin only      new create edit update destroy      (others -> proficient_projects_path, no flash)
#   staff or admin  requests approve_project revoke_project (others -> development_programs_path + alert)
#   show            ordered/in-progress/awarded buyer, staff or admin
#   complete_project, modals, badge text: signed in only
RSpec.describe "Proficient projects (HTTP contract)", type: :request,
  mutant_expression: "ProficientProjectsController*" do
  include ContentSpecHelpers
  include FailingMailServer

  let(:training) { create(:training, skill: create(:skill, name: "Technical")) }
  let!(:project) { create(:proficient_project, training: training, title: "Cool widget") }
  let(:buyer) { create(:user, :volunteer_with_dev_program) }

  def order_item_for(user, status: "In progress", pp: project)
    order = create(:order, :completed, user_id: user.id)
    create(:order_item, order: order, proficient_project: pp, status: status)
  end

  def project_params(**over)
    { proficient_project: { title: "Brand new project", description: "d", training_id: training.id,
                            level: "Beginner", cc: 5 }.merge(over) }
  end

  def submit_project(comments)
    put complete_project_proficient_projects_path, params: { id: project.id, order_item: { user_comments: comments } }
  end

  def run_jobs(&blk)
    perform_enqueued_jobs(&blk)
  end

  describe "guests" do
    it "are redirected to login on every action and nothing changes" do
      get proficient_projects_path
      expect(response).to redirect_to(login_path(back_to: "/proficient_projects"))
      get proficient_project_path(project)
      expect(response.location).to include("/login")
      expect { post proficient_projects_path, params: project_params }.not_to change(ProficientProject, :count)
      expect(response.location).to include("/login")
      expect { delete proficient_project_path(project) }.not_to change(ProficientProject, :count)
      post revoke_project_proficient_projects_path(oi_id: order_item_for(buyer).id)
      expect(response.location).to include("/login")
    end
  end

  describe "GET index / show",
    mutant_expression: ["ProficientProjectsController#index", "ProficientProjectsController#show"] do
    it "renders the index for any signed-in user, no program needed" do
      content_sign_in_as(:regular)
      get proficient_projects_path
      expect(response).to have_http_status(:ok)
    end

    it "show redirects a user who has not ordered the project (flash set after the redirect call)" do
      content_sign_in_as(:regular)
      get proficient_project_path(project)
      expect(response).to redirect_to(development_programs_path)
      expect(flash[:alert]).to eq("You cannot access this area.")
    end

    it "show says so in French for a French request" do
      content_sign_in_as(:regular)
      get proficient_project_path(project), params: { locale: "fr" }
      expect(flash[:alert]).to eq("Vous ne pouvez pas accéder à cette zone.")
    end

    ["In progress", "Awarded", "Waiting for approval"].each do |status|
      it "show renders for a buyer whose item is '#{status}'" do
        order_item_for(buyer, status: status)
        content_login!(buyer)
        get proficient_project_path(project)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Cool widget")
      end
    end

    it "show and edit render a gallery of several photos, each with its image" do
      photos = create_list(:photo, 3, proficient_project: project)
      content_sign_in_as(:admin)

      [proficient_project_path(project), edit_proficient_project_path(project)].each do |path|
        get path
        expect(response).to have_http_status(:ok)
        photos.each { |photo| expect(response.body).to include(photo.image.blob.signed_id) }
      end
    end

    it "show is refused for a buyer whose item was Revoked" do
      order_item_for(buyer, status: "Revoked")
      content_login!(buyer)
      get proficient_project_path(project)
      expect(response).to redirect_to(development_programs_path)
    end

    it "show is refused when the order is not Completed" do
      order = create(:order, user_id: buyer.id)
      create(:order_item, order: order, proficient_project: project)
      content_login!(buyer)
      get proficient_project_path(project)
      expect(response).to redirect_to(development_programs_path)
    end

    %i[staff admin].each do |role|
      it "show renders for #{role} without an order" do
        content_sign_in_as(role)
        get proficient_project_path(project)
        expect(response).to have_http_status(:ok)
      end
    end

    it "show 404s for an unknown project" do
      content_sign_in_as(:admin)
      get proficient_project_path(0)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "admin-only: new / edit / create / update / destroy" do
    %i[regular staff].each do |role|
      it "#{role} is sent home with the no-access message and changes nothing" do
        content_sign_in_as(role)
        get new_proficient_project_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
        get edit_proficient_project_path(project)
        expect(response).to redirect_to(root_path)
        expect { post proficient_projects_path, params: project_params }.not_to change(ProficientProject, :count)
        patch proficient_project_path(project), params: project_params(title: "Hacked")
        expect(project.reload.title).to eq("Cool widget")
        expect { delete proficient_project_path(project) }.not_to change(ProficientProject, :count)
        expect(response).to redirect_to(root_path)
      end
    end

    it "admin renders new and edit, with the price labelled in CCs" do
      content_sign_in_as(:admin)
      get new_proficient_project_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(">Cost in CCs</label>")
      expect(response.body).not_to include("Cc Points")
      get edit_proficient_project_path(project)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(">Cost in CCs</label>")
      expect(response.body).not_to include("Cc Points")
    end

    it "lists several stored files and processed videos, oldest first, on the edit form" do
      newer = create(:repo_file, proficient_project: project, created_at: 1.day.ago)
      older = create(:repo_file, proficient_project: project, created_at: 2.days.ago)
      newer.file.blob.update!(filename: "newer-file.pdf")
      older.file.blob.update!(filename: "older-file.pdf")
      later_video = create(:video, :with_video, proficient_project: project, processed: true, created_at: 1.day.ago)
      earlier_video = create(:video, :with_video, proficient_project: project, processed: true, created_at: 2.days.ago)
      later_video.video.first.blob.update!(filename: "later-video.mp4")
      earlier_video.video.first.blob.update!(filename: "earlier-video.mp4")
      content_sign_in_as(:admin)

      get edit_proficient_project_path(project)

      doc = Nokogiri::HTML5(response.body)
      listed = ->(container) { doc.css("#{container} td:first-child").map { |td| td.text.strip } }
      expect(listed.call("#file-container")).to eq(["older-file.pdf", "newer-file.pdf"])
      expect(listed.call("#video-container")).to eq(["earlier-video.mp4", "later-video.mp4"])
    end

    # The photo refusal examples inside cover the update action as well as create.
    # Categories and drop-off locations are created out of alphabetical order, so a page that
    # lists them unsorted shows them in the wrong order.
    def seed_form_choices
      create(:training, name_en: "Zulu welding")
      create(:training, name_en: "Alpha sewing")
      create(:drop_off_location, name: "Workshop Zed")
      create(:drop_off_location, name: "Annex Alpha")
    end

    def form_choices(html)
      doc = Nokogiri::HTML5(html)
      categories = doc.css("select#training_id_field option")
      locations = doc.css("select#proficient_project_drop_off_location_id option")
      { categories: categories.map { |o| [o.text, o["value"].to_i] },
        locations: locations.map(&:text) }
    end

    def expected_form_choices
      { categories: Training.order(:name_en).pluck(:name_en, :id),
        locations: ["No Location"] + DropOffLocation.order(:name).pluck(:name) }
    end

    describe "create",
             mutant_expression: ["ProficientProjectsController#create", "ProficientProjectsController#update"] do
      before { content_sign_in_as(:admin) }

      it "persists, capitalizes the title (before_save) and redirects to the project" do
        expect { post proficient_projects_path, params: project_params }.to change(ProficientProject, :count).by(1)
        pp = ProficientProject.find_by(title: "Brand new project".capitalize)
        expect(pp).to be_present
        expect(pp.level).to eq("Beginner")
        expect(response).to redirect_to(proficient_project_path(pp.id))
        expect(flash[:notice]).to eq("Proficient Project successfully created.")
      end

      it "says the project was created in French for a French request" do
        post proficient_projects_path, params: project_params.merge(locale: "fr")
        expect(flash[:notice]).to eq("Le projet de compétence a été créé.")
      end

      it "renders new with 422 for a blank or duplicate title" do
        expect { post proficient_projects_path, params: project_params(title: "") }.not_to change(ProficientProject, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(flash[:alert]).to eq("The project could not be created: A title is required.")
        post proficient_projects_path, params: project_params(title: "Cool widget")
        expect(response).to have_http_status(:unprocessable_content)
      end

      it "lists the categories and drop-off locations in name order on the form shown for a failed create" do
        seed_form_choices
        post proficient_projects_path, params: project_params(title: "")
        expect(response).to have_http_status(:unprocessable_content)
        expect(form_choices(response.body)).to eq(expected_form_choices)
        expect(form_choices(response.body)[:categories].size).to be >= 3
      end

      it "shows the create and update failure alerts on the rendered form only, not on the next page" do
        post proficient_projects_path, params: project_params(title: "")
        expect(response.body).to include("The project could not be created:")
        get proficient_projects_path
        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include("The project could not be created:")

        patch proficient_project_path(project), params: project_params(title: "")
        expect(response.body).to include("The changes could not be saved:")
        get proficient_projects_path
        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include("The changes could not be saved:")
      end

      it "refuses a title that differs from an existing one only by letter case" do
        expect { post proficient_projects_path, params: project_params(title: "cool widget") }.not_to change(ProficientProject, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(ProficientProject.where(title: "Cool widget").count).to eq(1)
      end

      it "refuses a level the form does not offer with a message and creates nothing" do
        expect { post proficient_projects_path, params: project_params(level: "Expert") }.not_to change(ProficientProject, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(flash[:alert]).to eq("The project could not be created: Level must be one of the levels the form offers")
      end

      it "refuses a training requirement level the form does not offer and creates neither the project nor the requirement" do
        t2 = create(:training)
        expect do
          post proficient_projects_path,
               params: project_params.merge(training_requirements_id: [t2.id], training_requirements_level: ["Expert"])
        end.not_to change { [ProficientProject.count, TrainingRequirement.count] }
        expect(response).to have_http_status(:unprocessable_content)
        expect(flash[:alert]).to eq("The project could not be created: Level must be one of the levels the form offers")
      end

      it "refuses required trainings sent without their levels with a message and creates nothing" do
        t2 = create(:training)
        expect do
          post proficient_projects_path, params: project_params.merge(training_requirements_id: [t2.id])
        end.not_to change { [ProficientProject.count, TrainingRequirement.count] }
        expect(response).to have_http_status(:unprocessable_content)
        expect(flash[:alert]).to eq("The project could not be created: Each required training needs a level.")
      end

      it "creates training requirements from parallel arrays" do
        t2 = create(:training)
        post proficient_projects_path,
             params: project_params.merge(training_requirements_id: [t2.id], training_requirements_level: ["Advanced"])
        pp = ProficientProject.find_by(title: "Brand new project".capitalize)
        expect(pp.training_requirements.map { |r| [r.training_id, r.level] }).to eq([[t2.id, "Advanced"]])
      end

      it "stores uploaded images as Photo rows with measured width and height" do
        post proficient_projects_path, params: project_params.merge(images: [content_png_upload])
        photo = ProficientProject.find_by(title: "Brand new project".capitalize).photos.first
        expect(photo.image).to be_attached
        expect([photo.width, photo.height].all?(&:positive?)).to be(true)
      end

      it "an unreadable image destroys the new project and redirects back with an alert" do
        expect do
          post proficient_projects_path, params: project_params.merge(images: [content_named_upload("x.png", content: "not an image", type: "image/png")])
        end.not_to change(ProficientProject, :count)
        expect(response).to redirect_to(proficient_projects_path)
        expect(flash[:alert]).to eq("The project was not created. x.png could not be read as a picture. Check that it is a valid image file and try again.")
      end

      it "an unreadable image on update saves nothing and names the file" do
        patch proficient_project_path(project),
              params: project_params(title: "Kept title").merge(images: [content_named_upload("x.png", content: "not an image", type: "image/png")])
        expect(project.reload.title).to eq("Cool widget")
        expect(response).to redirect_to(edit_proficient_project_path(project))
        expect(flash[:alert]).to eq("The project was not updated. x.png could not be read as a picture. Check that it is a valid image file and try again.")
        expect(flash[:notice]).to be_nil
      end

      {
        "an oversized photo" => [-> { content_png_upload_of_size(Photo::MAX_IMAGE_SIZE + 1) }, "is larger than 10 MB"],
        "a picture in an unaccepted format" => [-> { content_bmp_upload }, "Image"]
      }.each do |label, (upload, message)|
        it "refuses #{label} on create, creating nothing, and shows the photo's message" do
          expect do
            post proficient_projects_path, params: project_params.merge(images: [instance_exec(&upload)])
          end.to change(ProficientProject, :count).by(0).and change(Photo, :count).by(0)
          expect(response).to redirect_to(proficient_projects_path)
          expect(flash[:alert]).to start_with("The project was not created.").and include(message)
          expect(flash[:notice]).to be_nil
        end

        it "refuses #{label} on update, saving nothing and removing no photo" do
          kept = create(:photo, proficient_project: project)
          expect do
            patch proficient_project_path(project),
                  params: project_params(title: "Kept title").merge(images: [instance_exec(&upload)], deleteimages: kept.id.to_s)
          end.not_to change(Photo, :count)
          expect(project.reload.title).to eq("Cool widget")
          expect(Photo.exists?(kept.id)).to be(true)
          expect(kept.reload.image).to be_attached
          expect(response).to redirect_to(edit_proficient_project_path(project))
          expect(flash[:alert]).to start_with("The project was not updated.").and include(message)
          expect(flash[:notice]).to be_nil
        end
      end

      it "accepts allow-listed files (pdf, stl) and flags other content types but still creates the project" do
        post proficient_projects_path,
             params: project_params.merge(files: [content_pdf_upload, content_stl_upload,
                                                  content_named_upload("run.exe", type: "application/x-msdownload")])
        pp = ProficientProject.find_by(title: "Brand new project".capitalize)
        expect(pp.repo_files.map { |f| f.file.filename.to_s }).to contain_exactly("RepoFile1.pdf", "test.stl")
        expect(flash[:alert]).to eq("Make sure you only upload PDFs for the project files")
        expect(response).to redirect_to(proficient_project_path(pp.id))
      end

      it "mass-assignment: unpermitted keys (id) are dropped; permitted columns are written" do
        post proficient_projects_path, params: project_params(has_project_kit: true, is_virtual: true, id: 999_999)
        pp = ProficientProject.find_by(title: "Brand new project".capitalize)
        expect([pp.has_project_kit, pp.is_virtual]).to eq([true, true])
        expect(pp.id).not_to eq(999_999)
      end

      it "ignores the retired :proficient key (the column is gone and the key is no longer permitted)" do
        expect { post proficient_projects_path, params: project_params(proficient: true) }
          .to change(ProficientProject, :count).by(1)
      end
    end

    describe "update", mutant_expression: "ProficientProjectsController#update" do
      before { content_sign_in_as(:admin) }

      it "updates attributes, capitalizes, redirects with a notice" do
        patch proficient_project_path(project), params: project_params(title: "renamed thing", cc: 42)
        expect(project.reload.title).to eq("Renamed thing")
        expect(project.cc).to eq(42)
        expect(response).to redirect_to(proficient_project_path(project.id))
        expect(flash[:notice]).to eq("Proficient Project successfully updated.")
      end

      it "says the project was updated in French for a French request" do
        patch proficient_project_path(project), params: project_params(title: "renamed thing").merge(locale: "fr")
        expect(flash[:notice]).to eq("Le projet de compétence a été mis à jour.")
      end

      it "refuses a level the form does not offer with a message and keeps the stored one" do
        patch proficient_project_path(project), params: project_params(level: "Expert")
        expect(response).to have_http_status(:unprocessable_content)
        expect(flash[:alert]).to eq("The changes could not be saved: Level must be one of the levels the form offers")
        expect(project.reload.level).to eq("Beginner")
      end

      it "re-renders edit with 422 on a blank title" do
        patch proficient_project_path(project), params: project_params(title: "")
        expect(response).to have_http_status(:unprocessable_content)
        expect(flash[:alert]).to eq("The changes could not be saved: A title is required.")
      end

      it "shows the failure alert on the rendered edit form only, not on the next page" do
        patch proficient_project_path(project), params: project_params(title: "")
        expect(response.body).to include("The changes could not be saved:")
        get proficient_projects_path
        expect(response.body).not_to include("The changes could not be saved:")
      end

      it "lists the categories and drop-off locations in name order on the form shown for a failed update" do
        seed_form_choices
        patch proficient_project_path(project), params: project_params(title: "")
        expect(response).to have_http_status(:unprocessable_content)
        expect(form_choices(response.body)).to eq(expected_form_choices)
        expect(form_choices(response.body)[:categories].size).to be >= 3
      end

      it "keeps a ticked video when the edit is refused" do
        video = create(:video, :with_video, proficient_project: project)
        params = project_params(title: "").merge(deletevideos: "#{video.video.first.id},")
        patch proficient_project_path(project), params: params
        expect(response).to have_http_status(:unprocessable_content)
        expect(Video.exists?(video.id)).to be(true)
        expect(video.reload.video).to be_attached
      end

      it "lists the stored photos on a failed update's form, reading their images in a constant number of queries" do
        create(:photo, proficient_project: project)
        failed_update = -> { patch proficient_project_path(project), params: project_params(title: "") }
        few = selects_on("active_storage_blobs", &failed_update)
        2.times { create(:photo, proficient_project: project) }
        many = selects_on("active_storage_blobs", &failed_update)

        expect(response).to have_http_status(:unprocessable_content)
        expect(Nokogiri::HTML5(response.body).css("#image-container .image-item").size).to eq(3)
        expect(many.size).to eq(few.size)
      end

      it "lists the stored files and processed videos, oldest first, on the form shown for a failed update" do
        # created newest first, so listing by id would give the wrong order
        newer = create(:repo_file, proficient_project: project, created_at: 1.day.ago)
        older = create(:repo_file, proficient_project: project, created_at: 2.days.ago)
        newer.file.blob.update!(filename: "newer-file.pdf")
        older.file.blob.update!(filename: "older-file.pdf")
        later_video = create(:video, :with_video, proficient_project: project, processed: true, created_at: 1.day.ago)
        earlier_video = create(:video, :with_video, proficient_project: project, processed: true,
                                                    created_at: 2.days.ago)
        pending_video = create(:video, :with_video, proficient_project: project, processed: false)
        later_video.video.first.blob.update!(filename: "later-video.mp4")
        earlier_video.video.first.blob.update!(filename: "earlier-video.mp4")
        pending_video.video.first.blob.update!(filename: "pending-video.mp4")

        patch proficient_project_path(project), params: project_params(title: "")

        doc = Nokogiri::HTML5(response.body)
        listed = ->(container) { doc.css("#{container} td:first-child").map { |td| td.text.strip } }
        expect(listed.call("#file-container")).to eq(["older-file.pdf", "newer-file.pdf"])
        expect(listed.call("#video-container")).to eq(["earlier-video.mp4", "later-video.mp4"])
      end

      it "adds new images and deletes the ticked image" do
        photo = create(:photo, proficient_project: project)
        patch proficient_project_path(project),
              params: project_params.merge(images: [content_png_upload], deleteimages: "#{photo.id},")
        # the new upload is also named avatar.png/test.png; the old one was purged by filename
        expect(project.reload.photos.count).to eq(1)
        expect(Photo.exists?(photo.id)).to be(false)
      end

      it "removes the stored image of a ticked photo once the update has committed" do
        photo = create(:photo, proficient_project: project)
        blob = photo.image.blob
        perform_enqueued_jobs do
          patch proficient_project_path(project), params: project_params.merge(deleteimages: "#{photo.id},")
        end
        expect(Photo.exists?(photo.id)).to be(false)
        expect(ActiveStorage::Blob.exists?(blob.id)).to be(false)
      end

      it "keeps a ticked photo, its row and its stored image, when a later step of the update fails" do
        photo = create(:photo, proficient_project: project)
        blob = photo.image.blob
        allow_any_instance_of(RepoFile).to receive(:save).and_raise(ActiveRecord::StatementInvalid, "boom")
        perform_enqueued_jobs do
          patch proficient_project_path(project),
                params: project_params(title: "Kept title").merge(deleteimages: "#{photo.id},", files: [content_pdf_upload])
        end
        expect(response).to have_http_status(:internal_server_error)
        expect(project.reload.title).to eq("Cool widget")
        expect(Photo.exists?(photo.id)).to be(true)
        expect(blob.service.exist?(blob.key)).to be(true)
      end

      it "adds uploaded files and deletes the ticked file" do
        rf = create(:repo_file, proficient_project: project)
        patch proficient_project_path(project),
              params: project_params.merge(files: [content_pdf_upload], deletefiles: "#{rf.id},")
        expect(RepoFile.exists?(rf.id)).to be(false)
        expect(project.reload.repo_files.count).to eq(1)
      end

      it "adds uploaded files without touching the existing ones" do
        rf = create(:repo_file, proficient_project: project)
        patch proficient_project_path(project), params: project_params.merge(files: [content_pdf_upload])
        expect(project.reload.repo_files.count).to eq(2)
        expect(RepoFile.exists?(rf.id)).to be(true)
      end

      it "removes only the ticked file when another file has a similar or the same name" do
        keep_same = create(:repo_file, proficient_project: project)
        ticked = create(:repo_file, proficient_project: project)
        other = create(:repo_file, proficient_project: project)
        keep_same.file.blob.update!(filename: ticked.file.filename.to_s)
        other.file.blob.update!(filename: "x#{ticked.file.filename}")
        patch proficient_project_path(project), params: project_params.merge(deletefiles: "#{ticked.id},")
        expect(project.reload.repo_files.pluck(:id)).to contain_exactly(keep_same.id, other.id)
      end

      it "removes only the ticked photo when another photo has the same filename" do
        ticked = create(:photo, proficient_project: project)
        keep = create(:photo, proficient_project: project)
        keep.image.blob.update!(filename: ticked.image.filename.to_s)
        patch proficient_project_path(project), params: project_params.merge(deleteimages: "#{ticked.id},")
        expect(project.reload.photos.pluck(:id)).to eq([keep.id])
      end

      it "removes ticked videos spread across two video records and keeps the others" do
        v1 = create(:video, :with_video, proficient_project: project)
        v2 = create(:video, :with_video, proficient_project: project)
        v3 = create(:video, :with_video, proficient_project: project)
        ticked = [v1.video.first.id, v2.video.first.id]
        patch proficient_project_path(project), params: project_params.merge(deletevideos: ticked.join(","))
        expect(Video.where(id: [v1.id, v2.id])).to be_empty
        expect(Video.exists?(v3.id)).to be(true)
        expect(v3.reload.video).to be_attached
        expect(response).to redirect_to(proficient_project_path(project.id))
      end

      it "deletes a video by id from the deletevideos list" do
        video = create(:video, :with_video, proficient_project: project)
        video_id = video.video.first.id
        patch proficient_project_path(project), params: project_params.merge(deletevideos: "#{video_id},")
        expect(Video.exists?(video.id)).to be(false)
        expect(ActiveStorage::Attachment.exists?(video_id)).to be(false)
      end

      it "removes no photo, file or video of another project ticked by id" do
        elsewhere = create(:proficient_project)
        photo = create(:photo, proficient_project: elsewhere)
        file = create(:repo_file, proficient_project: elsewhere)
        video = create(:video, :with_video, proficient_project: elsewhere)
        patch proficient_project_path(project),
              params: project_params.merge(deleteimages: "#{photo.id},", deletefiles: "#{file.id},",
                                           deletevideos: "#{video.video.first.id},")
        expect(response).to redirect_to(proficient_project_path(project.id))
        expect(photo.reload.image).to be_attached
        expect(file.reload.file).to be_attached
        expect(video.reload.video).to be_attached
      end

      describe "training requirements", mutant_expression: "ProficientProjectsController#update" do
        let(:t2) { create(:training) }
        let!(:existing) { create(:training_requirement, :"3d_printing", proficient_project: project) }

        def requirement_pairs
          project.reload.training_requirements.map { |r| [r.training_id, r.level] }
        end

        it "replaces the set with the submitted one" do
          patch proficient_project_path(project),
                params: project_params.merge(training_requirements_id: [t2.id], training_requirements_level: ["Advanced"])
          expect(requirement_pairs).to eq([[t2.id, "Advanced"]])
        end

        it "keeps the rows that are resubmitted unchanged and adds the new ones" do
          patch proficient_project_path(project),
                params: project_params.merge(
                  training_requirements_id: [existing.training_id, t2.id],
                  training_requirements_level: [existing.level, "Advanced"]
                )
          expect(project.reload.training_requirements.pluck(:id)).to include(existing.id)
          expect(requirement_pairs).to contain_exactly([existing.training_id, existing.level], [t2.id, "Advanced"])
        end

        it "refuses a requirement level the form does not offer with a message and keeps the stored set" do
          patch proficient_project_path(project),
                params: project_params(title: "Renamed").merge(training_requirements_id: [t2.id],
                                                               training_requirements_level: ["Expert"])
          expect(response).to have_http_status(:unprocessable_content)
          expect(flash[:alert]).to eq("The changes could not be saved: Level must be one of the levels the form offers")
          expect(requirement_pairs).to eq([[existing.training_id, existing.level]])
          expect(project.title).to eq("Cool widget")
        end

        it "refuses required trainings sent without their levels with a message and keeps the stored set" do
          patch proficient_project_path(project),
                params: project_params(title: "Renamed").merge(training_requirements_id: [t2.id])
          expect(response).to have_http_status(:unprocessable_content)
          expect(flash[:alert]).to eq("The changes could not be saved: Each required training needs a level.")
          expect(requirement_pairs).to eq([[existing.training_id, existing.level]])
          expect(project.title).to eq("Cool widget")
        end

        it "saves nothing, requirements included, when the edit fails validation" do
          patch proficient_project_path(project),
                params: project_params(title: "").merge(training_requirements_id: [t2.id], training_requirements_level: ["Advanced"])
          expect(response).to have_http_status(:unprocessable_content)
          expect(requirement_pairs).to eq([[existing.training_id, existing.level]])
        end

        it "removes every requirement when the form is submitted with none left" do
          patch proficient_project_path(project), params: project_params.merge(training_requirements_managed: "1")
          expect(project.reload.training_requirements).to be_empty
        end

        it "leaves the requirements alone when the request does not carry them" do
          patch proficient_project_path(project), params: project_params
          expect(project.reload.training_requirements.pluck(:id)).to eq([existing.id])
        end
      end
    end

    describe "destroy", mutant_expression: "ProficientProjectsController#destroy" do
      before { content_sign_in_as(:admin) }

      it "hard-deletes with dependents (photos, requirements, kits, order items) and redirects" do
        create(:photo, proficient_project: project)
        create(:project_kit, proficient_project: project)
        order_item_for(buyer)
        expect { delete proficient_project_path(project) }
          .to change(ProficientProject, :count).by(-1)
          .and change(Photo, :count).by(-1)
          .and change(ProjectKit, :count).by(-1)
          .and change(OrderItem, :count).by(-1)
        expect(response).to redirect_to(proficient_projects_path)
        expect(flash[:notice]).to eq("Proficient Project has been successfully deleted.")
      end

      it "says the project was deleted in French for a French request" do
        delete proficient_project_path(project), params: { locale: "fr" }
        expect(flash[:notice]).to eq("Le projet de compétence a été supprimé.")
      end

      it "refuses to delete a project whose sessions hold certifications, keeping all of it" do
        record = create(:proficient_project_session, proficient_project: project)
        expect { delete proficient_project_path(project) }
          .not_to change { [ProficientProject.count, ProficientProjectSession.count, Certification.unscoped.count] }
        expect(Certification.unscoped.exists?(record.certification_id)).to be(true)
        expect(response).to redirect_to(proficient_project_path(project))
        expect(flash[:alert]).to start_with("The proficient project was not deleted.")
        expect(flash[:alert]).to include("This project has sessions and cannot be deleted.")
      end

      it "answers 422 for JSON when the project cannot be deleted" do
        create(:proficient_project_session, proficient_project: project)
        delete proficient_project_path(project, format: :json)
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["errors"].to_sentence).to include("This project has sessions and cannot be deleted.")
        expect(ProficientProject.exists?(project.id)).to be(true)
      end

      it "answers 204 for JSON" do
        delete proficient_project_path(project, format: :json)
        expect(response).to have_http_status(:no_content)
      end
    end
  end

  describe "GET requests (staff queue)", mutant_expression: "ProficientProjectsController#requests" do
    it "sends a regular user home with the no-access message" do
      content_sign_in_as(:regular)
      get requests_proficient_projects_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
    end

    %i[staff admin].each do |role|
      it "renders for #{role}" do
        order_item_for(buyer, status: "Waiting for approval")
        content_sign_in_as(role)
        get requests_proficient_projects_path
        expect(response).to have_http_status(:ok)
      end
    end

    it "lists a request without user comments with an empty comments cell" do
      order_item_for(buyer, status: "Waiting for approval").update_columns(user_comments: nil)
      content_sign_in_as(:staff)
      get requests_proficient_projects_path
      expect(response).to have_http_status(:ok)
      cells = Nokogiri::HTML(response.body).css("#prof-proj-requests tr td:nth-child(4)").map(&:text)
      expect(cells).to eq([""])
    end

    def request_on(time, user, pp, comments, filename)
      travel_to(time) do
        item = order_item_for(user, status: "Waiting for approval", pp: pp)
        item.files.attach(io: StringIO.new(filename), filename: filename, content_type: "text/plain")
        item.update!(user_comments: comments)
      end
    end

    it "lists several requests, oldest first, with each buyer, project, comments and files" do
      other_buyer = create(:user, :volunteer_with_dev_program)
      other_project = create(:proficient_project, training: training, title: "Second widget")
      request_on(Time.zone.local(2026, 3, 9, 12), other_buyer, other_project, "second comment", "plan.txt")
      request_on(Time.zone.local(2026, 3, 8, 12), buyer, project, "first comment", "notes.txt")
      content_sign_in_as(:staff)
      get requests_proficient_projects_path
      expect(response).to have_http_status(:ok)
      rows = Nokogiri::HTML(response.body).css("#prof-proj-requests tr:has(td)").map do |tr|
        tr.css("td").first(5).map { |td| td.text.squish }
      end
      expect(rows).to eq([
                           [buyer.username, "Cool widget", "2026/03/08", "first comment", "notes.txt"],
                           [other_buyer.username, "Second widget", "2026/03/09", "second comment", "plan.txt"]
                         ])
    end
  end

  # The alert on the page the member ends up on, after every redirect.
  def alert_on_landing_page
    follow_redirect! while response.redirect?
    Nokogiri::HTML(response.body).css("[role=alert]").text.squish
  end

  describe "PUT complete_project",
           mutant_expression: %w[ProficientProjectsController#complete_project ProficientProjectsController#submit
                                 ProficientProjectsController#submission_refusal] do
    it "moves the buyer's item to Waiting for approval and emails admin + user" do
      oi = order_item_for(buyer)
      content_login!(buyer)
      ActionMailer::Base.deliveries.clear
      run_jobs do
        put complete_project_proficient_projects_path,
            params: { id: project.id, order_item: { user_comments: "done!" } }
      end
      expect(oi.reload.status).to eq("Waiting for approval")
      expect(oi.user_comments).to eq("done!")
      expect(response).to redirect_to(project_path_for(project))
      expect(flash[:notice]).to start_with("Congratulations on submitting")
      mails = ActionMailer::Base.deliveries
      expect(mails.map(&:to)).to contain_exactly(["makerspace@uottawa.ca"], [buyer.email])
      expect(mails.map(&:subject)).to contain_exactly(
        "A new proficient project needs to be evaluated", "Your Proficient Project Request"
      )
    end

    it "shows the success page for a saved submission when the mail server refuses the mails" do
      oi = order_item_for(buyer)
      content_login!(buyer)
      ActionMailer::Base.deliveries.clear
      with_failing_mail_server do
        submit_project("done!")
      end
      expect(response).to redirect_to(project_path_for(project))
      expect(flash[:notice]).to start_with("Congratulations on submitting")
      expect(oi.reload.status).to eq("Waiting for approval")
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries.map(&:to)).to contain_exactly(["makerspace@uottawa.ca"], [buyer.email])
    end

    it "stores the uploaded files with the submission" do
      oi = order_item_for(buyer)
      content_login!(buyer)
      put complete_project_proficient_projects_path,
          params: { id: project.id, order_item: { user_comments: "done!", files: [content_pdf_upload] } }
      expect(oi.reload.status).to eq("Waiting for approval")
      expect(oi.files.map { |f| f.filename.to_s }).to eq(["RepoFile1.pdf"])
    end

    it "keeps the submitted files when an admin approves or revokes without sending files" do
      oi = order_item_for(buyer, status: "Waiting for approval")
      oi.files.attach(io: StringIO.new("pdf bytes"), filename: "submitted.pdf", content_type: "application/pdf")
      content_login!(create(:user, :admin))
      post approve_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "ok" } }
      expect(oi.reload.status).to eq("Awarded")
      expect(oi.files.map { |f| f.filename.to_s }).to eq(["submitted.pdf"])
    end

    # Another request changes the item (or its order) between this one finding it and saving it.
    def meanwhile(&change)
      allow_any_instance_of(ProficientProjectsController).to receive(:submission_params).and_wrap_original do |original|
        change.call
        original.call
      end
    end

    it "submits once when the same submission is sent twice at the same moment" do
      oi = order_item_for(buyer)
      content_login!(buyer)
      ActionMailer::Base.deliveries.clear
      meanwhile { OrderItem.where(id: oi.id).update_all(status: "Waiting for approval", user_comments: "first") }
      run_jobs do
        put complete_project_proficient_projects_path,
            params: { id: project.id, order_item: { user_comments: "second", files: [content_pdf_upload] } }
      end
      expect(flash[:alert]).to eq("This project can only be submitted while it is in progress.")
      expect(flash[:notice]).to be_nil
      expect(response).to redirect_to(project_path_for(project))
      expect(oi.reload).to have_attributes(status: "Waiting for approval", user_comments: "first")
      expect(oi.files).not_to be_attached
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(alert_on_landing_page).to include("This project can only be submitted while it is in progress.")
    end

    it "leaves an item whose order is cancelled at the same moment as it was" do
      oi = order_item_for(buyer)
      content_login!(buyer)
      ActionMailer::Base.deliveries.clear
      meanwhile { oi.order.cancel!(by: create(:user, :admin)) }
      run_jobs { submit_project("late") }
      expect(flash[:alert]).to eq("That submission belongs to a cancelled order, so it was left as it is.")
      expect(oi.reload.status).to eq("In progress")
      expect(oi.user_comments).not_to eq("late")
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(alert_on_landing_page).to include("That submission belongs to a cancelled order, so it was left as it is.")
    end

    it "names a refused file type and writes nothing" do
      oi = order_item_for(buyer)
      content_login!(buyer)
      ActionMailer::Base.deliveries.clear
      zip = StringIO.new("PK\x03\x04 zip")
      upload = Rack::Test::UploadedFile.new(zip, "application/zip", original_filename: "a.zip")
      stored = -> { [ActiveStorage::Blob.count, ActiveStorage::Attachment.count] }
      before = stored.call
      run_jobs do
        put complete_project_proficient_projects_path,
            params: { id: project.id, order_item: { user_comments: "zip", files: [upload] } }
      end
      expect(stored.call).to eq(before)
      expect(flash[:alert]).to start_with("#{I18n.t('errors.shop.projects.submit_invalid')} ")
      expect(oi.reload.status).to eq("In progress")
      expect(oi.user_comments).not_to eq("zip")
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(alert_on_landing_page).to include(I18n.t("errors.shop.projects.submit_invalid"))
    end

    it "submits nothing of another project when this project's item is no longer in progress" do
      other = order_item_for(buyer, pp: create(:proficient_project, training: training, title: "Other widget"))
      order_item_for(buyer, status: "Awarded")
      content_login!(buyer)
      submit_project("this one")
      expect(flash[:alert]).to eq("This project can only be submitted while it is in progress.")
      expect(other.reload.status).to eq("In progress")
    end

    it "submits nothing for another member's item in progress" do
      oi = order_item_for(buyer)
      content_login!(create(:user, :volunteer_with_dev_program))
      ActionMailer::Base.deliveries.clear
      run_jobs { submit_project("not mine") }
      expect(oi.reload.status).to eq("In progress")
      expect(oi.user_comments).not_to eq("not mine")
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(alert_on_landing_page).to include("This project hasn't been found")
    end

    it "the admin email goes to mtc@uottawa.ca for non-technical skills" do
      training.skill.update!(name: "Professional")
      order_item_for(buyer)
      content_login!(buyer)
      ActionMailer::Base.deliveries.clear
      run_jobs { submit_project("x") }
      expect(ActionMailer::Base.deliveries.flat_map(&:to)).to include("mtc@uottawa.ca")
    end

    it "alerts and sends nothing when the user never ordered it" do
      content_sign_in_as(:regular)
      ActionMailer::Base.deliveries.clear
      run_jobs { submit_project("x") }
      expect(flash[:alert]).to eq("This project hasn't been found")
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    ["Awarded", "Revoked", "Waiting for approval"].each do |status|
      it "does not resubmit a #{status} item: status, comments and emails stay as they were" do
        oi = order_item_for(buyer, status: status)
        content_login!(buyer)
        ActionMailer::Base.deliveries.clear
        run_jobs { submit_project("again") }
        # only an In progress item can be submitted
        expect(oi.reload.status).to eq(status)
        expect(oi.user_comments).not_to eq("again")
        expect(flash[:alert]).to eq("This project can only be submitted while it is in progress.")
        expect(response).to redirect_to(project_path_for(project))
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
        expect(alert_on_landing_page).to include("This project can only be submitted while it is in progress.")
      end
    end

    it "does not submit an item whose order is not paid (unpaid cart)" do
      cart = create(:order, user_id: buyer.id)
      expect(cart.order_status.name).not_to eq("Completed")
      oi = create(:order_item, order: cart, proficient_project: project, status: "In progress")
      content_login!(buyer)
      ActionMailer::Base.deliveries.clear
      run_jobs { submit_project("free") }
      expect(oi.reload.status).to eq("In progress")
      expect(flash[:alert]).to eq("This project hasn't been found")
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "says why a submission could not be saved" do
      oi = order_item_for(buyer)
      content_login!(buyer)
      allow_any_instance_of(OrderItem).to receive(:update) do |item|
        item.errors.add(:files, "must be a PDF")
        false
      end
      submit_project("x")
      expect(flash[:alert]).to eq("The submission could not be saved. Check the allowed file types: Files must be a PDF")
      expect(oi.reload.status).to eq("In progress")
    end

    it "submits the paid item, not an unpaid cart item for the same project" do
      cart_item = create(:order_item, order: create(:order, user_id: buyer.id), proficient_project: project, status: "In progress")
      paid = order_item_for(buyer)
      content_login!(buyer)
      put complete_project_proficient_projects_path, params: { id: project.id, order_item: { user_comments: "ok" } }
      expect(paid.reload.status).to eq("Waiting for approval")
      expect(cart_item.reload.status).to eq("In progress")
    end

    it "submits the In progress item when the user also holds an older Awarded one" do
      awarded = order_item_for(buyer, status: "Awarded")
      current = order_item_for(buyer, status: "In progress")
      content_login!(buyer)
      put complete_project_proficient_projects_path, params: { id: project.id, order_item: { user_comments: "second" } }
      expect(current.reload.status).to eq("Waiting for approval")
      expect(awarded.reload.status).to eq("Awarded")
    end

    it "leaves the staff comment unset when one is posted with the submission" do
      oi = order_item_for(buyer)
      content_login!(buyer)
      put complete_project_proficient_projects_path,
          params: { id: project.id, order_item: { user_comments: "done", admin_comments: "approved already" } }
      oi.reload
      expect(oi.status).to eq("Waiting for approval")
      expect(oi.user_comments.to_s).to eq("done")
      expect(oi.admin_comments).to be_blank
    end

    it "stores attached submission files on the order item" do
      oi = order_item_for(buyer)
      content_login!(buyer)
      put complete_project_proficient_projects_path,
          params: { id: project.id, order_item: { user_comments: "x", files: [content_pdf_upload] } }
      expect(oi.reload.files.map { |f| f.filename.to_s }).to eq(["RepoFile1.pdf"])
    end

    it "redirects with the parameter_missing alert when order_item is absent" do
      order_item_for(buyer)
      content_login!(buyer)
      put complete_project_proficient_projects_path, params: { id: project.id }
      expect(response).to redirect_to(root_path)
    end
  end

  describe "approve_project / revoke_project via GET" do
    # both are POST only; a GET (link, prefetch, image tag) changes nothing
    it "neither approves nor revokes on a plain GET" do
      oi = order_item_for(buyer)
      oi.update!(status: "Waiting for approval")
      content_login!(create(:user, :admin))
      expect { get "/proficient_projects/approve_project", params: { oi_id: oi.id, order_item: { admin_comments: "x" } } }
        .not_to(change { oi.reload.status })
      expect { get "/proficient_projects/revoke_project", params: { oi_id: oi.id, order_item: { admin_comments: "x" } } }
        .not_to(change { oi.reload.status })
      expect(oi.status).to eq("Waiting for approval")
    end
  end

  describe "POST approve_project", mutant_expression: "ProficientProjectsController#approve_project" do
    let!(:oi) { order_item_for(buyer, status: "Waiting for approval") }

    it "refuses a regular user and the buyer themself" do
      content_login!(buyer)
      post approve_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "x" } }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      expect(oi.reload.status).to eq("Waiting for approval")
    end

    it "refuses a regular user in French for a French request" do
      content_login!(buyer)
      post approve_project_proficient_projects_path,
           params: { oi_id: oi.id, order_item: { admin_comments: "x" }, locale: "fr" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Vous n'avez pas accès à cette page.")
      expect(oi.reload.status).to eq("Waiting for approval")
    end

    it "shows the approval on the staff queue in French for a French request" do
      content_sign_in_as(:admin)
      post approve_project_proficient_projects_path,
           params: { oi_id: oi.id, order_item: { admin_comments: "ok" }, locale: "fr" }
      follow_redirect!
      banners = Nokogiri::HTML(response.body).css("#flash .alert[role=alert]")
      expect(banners.map { |banner| banner.text.strip }).to eq(["Le projet a été approuvé !"])
    end

    %i[staff admin].each do |role|
      it "#{role}: awards, creates the session and certification, emails 'Passed'" do
        user = content_sign_in_as(role)
        ActionMailer::Base.deliveries.clear
        expect do
          post approve_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "great" } }
        end.to change(ProficientProjectSession, :count).by(1).and change(Certification, :count).by(1)
        expect(oi.reload.status).to eq("Awarded")
        expect(oi.admin_comments).to eq("great")
        expect(ProficientProjectSession.last.user_id).to eq(user.id)
        expect(Certification.last).to have_attributes(user_id: buyer.id, level: "Beginner")
        expect(response).to redirect_to(requests_proficient_projects_path) if role == :admin
        expect(response).to redirect_to(proficient_project_path(project)) if role == :staff
        expect(flash[:notice]).to eq("The project has been approved!")
        mail = ActionMailer::Base.deliveries.last
        expect(mail.to).to eq([buyer.email])
        expect(mail.subject).to eq("Your Proficient Project Results")
      end
    end

    it "leaves the member's own comment as it was when one is posted with the approval" do
      oi.update!(user_comments: "member note")
      content_sign_in_as(:admin)
      post approve_project_proficient_projects_path,
           params: { oi_id: oi.id, order_item: { admin_comments: "fine", user_comments: "rewritten" } }
      oi.reload
      expect(oi.status).to eq("Awarded")
      expect(oi.admin_comments).to eq("fine")
      expect(oi.user_comments.to_s).to eq("member note")
    end

    it "does not attach files posted with the approval" do
      content_sign_in_as(:admin)
      post approve_project_proficient_projects_path,
           params: { oi_id: oi.id, order_item: { admin_comments: "fine", files: [content_pdf_upload] } }
      oi.reload
      expect(oi.status).to eq("Awarded")
      expect(oi.admin_comments).to eq("fine")
      expect(oi.files).not_to be_attached
    end

    it "keeps the submission files already stored when files are posted with the approval" do
      oi.files.attach(content_pdf_upload)
      content_sign_in_as(:admin)
      expect do
        post approve_project_proficient_projects_path,
             params: { oi_id: oi.id, order_item: { admin_comments: "fine", files: [content_pdf_upload] } }
      end.not_to(change { oi.reload.files.blobs.map(&:id) })
      expect(oi.status).to eq("Awarded")
    end

    it "an unknown order item flashes an error and redirects to the staff queue (admin)" do
      content_sign_in_as(:admin)
      post approve_project_proficient_projects_path, params: { oi_id: 0, order_item: { admin_comments: "x" } }
      expect(flash[:alert]).to eq("That project submission was not found. It may have been removed.")
    end

    it "says the submission was not found in French" do
      content_sign_in_as(:admin)
      post approve_project_proficient_projects_path, params: { oi_id: 0, order_item: { admin_comments: "x" }, locale: "fr" }
      expect(flash[:alert]).to eq("Cette soumission de projet est introuvable. Elle a peut-être été supprimée.")
    end

    it "a missing or stale oi_id redirects staff to the queue with the error flash instead of 500ing" do
      content_sign_in_as(:staff)
      post approve_project_proficient_projects_path, params: { order_item: { admin_comments: "x" } }
      expect(response).to redirect_to(requests_proficient_projects_path)
      post approve_project_proficient_projects_path, params: { oi_id: 0, order_item: { admin_comments: "x" } }
      expect(response).to redirect_to(requests_proficient_projects_path)
      expect(flash[:alert]).to eq("That project submission was not found. It may have been removed.")
    end

    it "approving the same item twice creates one session and one certification" do
      content_sign_in_as(:admin)
      ActionMailer::Base.deliveries.clear
      2.times { post approve_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "x" } } }
      # approval is guarded on 'Waiting for approval', so a replay is refused
      expect(ProficientProjectSession.where(proficient_project_id: project.id).count).to eq(1)
      expect(Certification.where(user_id: buyer.id).count).to eq(1)
      expect(flash[:alert]).to eq("That submission is no longer waiting for approval; it may already have been approved or revoked.")
      expect(ActionMailer::Base.deliveries.size).to eq(1)
    end

    it "approves a revoked item, granting the badge again" do
      item = order_item_for(buyer, status: "Revoked")
      content_sign_in_as(:staff)
      expect do
        post approve_project_proficient_projects_path, params: { oi_id: item.id, order_item: { admin_comments: "x" } }
      end.to change(ProficientProjectSession, :count).by(1).and change(Certification, :count).by(1)
      expect(item.reload.status).to eq("Awarded")
    end

    ["In progress", "Awarded"].each do |status|
      it "does not approve a #{status} item" do
        item = order_item_for(buyer, status: status)
        content_sign_in_as(:staff)
        ActionMailer::Base.deliveries.clear
        expect do
          post approve_project_proficient_projects_path, params: { oi_id: item.id, order_item: { admin_comments: "x" } }
        end.to change(ProficientProjectSession, :count).by(0).and change(Certification, :count).by(0)
        expect(item.reload.status).to eq(status)
        expect(flash[:alert]).to eq("That submission is no longer waiting for approval; it may already have been approved or revoked.")
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
      end
    end

    it "does not award, certify or email when the session fails to save" do
      content_sign_in_as(:admin)
      ActionMailer::Base.deliveries.clear
      allow(ProficientProjectSession).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(ProficientProjectSession.new))
      expect do
        post approve_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "x" } }
      end.to change(Certification, :count).by(0)
      expect(oi.reload.status).to eq("Waiting for approval")
      expect(flash[:alert]).to eq("The approval could not be saved, so no badge was awarded:")
      expect(flash[:notice]).to be_nil
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "approves a second project for the same training and level without a second certification" do
      other_project = create(:proficient_project, training: training, level: project.level, title: "Second widget")
      second = order_item_for(buyer, status: "Waiting for approval", pp: other_project)
      content_sign_in_as(:admin)
      post approve_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "x" } }
      granted = Certification.find_by!(user_id: buyer.id)
      expect do
        post approve_project_proficient_projects_path, params: { oi_id: second.id, order_item: { admin_comments: "x" } }
      end.not_to change(Certification, :count)
      expect(second.reload.status).to eq("Awarded")
      expect(ProficientProjectSession.where(proficient_project: other_project)).to be_empty
      expect(granted.reload).to be_active
      expect(ProficientProjectSession.find_by(proficient_project: project).destroy).to be(false)
    end

    it "still grants a certification for another level of the same training" do
      other_project = create(:proficient_project, training: training, level: "Advanced", title: "Advanced widget")
      second = order_item_for(buyer, status: "Waiting for approval", pp: other_project)
      content_sign_in_as(:admin)
      post approve_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "x" } }
      expect do
        post approve_project_proficient_projects_path, params: { oi_id: second.id, order_item: { admin_comments: "x" } }
      end.to change(Certification, :count).by(1)
    end
  end

  describe "POST revoke_project", mutant_expression: "ProficientProjectsController#revoke_project" do
    let!(:oi) { order_item_for(buyer, status: "Waiting for approval") }

    it "leaves the member's own comment as it was when one is posted with the revocation" do
      oi.update!(user_comments: "member note")
      content_sign_in_as(:admin)
      post revoke_project_proficient_projects_path,
           params: { oi_id: oi.id, order_item: { admin_comments: "no", user_comments: "rewritten" } }
      oi.reload
      expect(oi.status).to eq("Revoked")
      expect(oi.admin_comments).to eq("no")
      expect(oi.user_comments.to_s).to eq("member note")
    end

    it "keeps the submission files already stored when files are posted with the revocation" do
      oi.files.attach(content_pdf_upload)
      content_sign_in_as(:admin)
      expect do
        post revoke_project_proficient_projects_path,
             params: { oi_id: oi.id, order_item: { admin_comments: "no", files: [content_pdf_upload] } }
      end.not_to(change { oi.reload.files.blobs.map(&:id) })
      expect(oi.status).to eq("Revoked")
      expect(oi.admin_comments).to eq("no")
    end

    it "refuses a regular user and the item's own buyer, changing and emailing nothing" do
      [create(:user, :regular_user), buyer].each do |user|
        content_login!(user)
        ActionMailer::Base.deliveries.clear
        post revoke_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "gotcha" } }
        # revoke_project is behind the staff gate
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
        expect(oi.reload.status).to eq("Waiting for approval")
        expect(oi.admin_comments).to be_blank
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
      end
    end

    it "sends a guest to login without revoking" do
      post revoke_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "gotcha" } }
      expect(response.location).to include("/login")
      expect(oi.reload.status).to eq("Waiting for approval")
    end

    %i[staff admin].each do |role|
      it "#{role}: revokes the item and emails the buyer 'Failed'" do
        content_sign_in_as(role)
        ActionMailer::Base.deliveries.clear
        post revoke_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "gotcha" } }
        expect(oi.reload.status).to eq("Revoked")
        expect(oi.admin_comments).to eq("gotcha")
        expect(flash[:alert_yellow]).to eq("The project has been revoked.")
        expect(response).to redirect_to(requests_proficient_projects_path)
        expect(ActionMailer::Base.deliveries.last.to).to eq([buyer.email])
      end
    end

    it "shows the revocation as a warning on the staff queue in French for a French request" do
      content_sign_in_as(:admin)
      post revoke_project_proficient_projects_path,
           params: { oi_id: oi.id, order_item: { admin_comments: "no" }, locale: "fr" }
      follow_redirect!
      banners = Nokogiri::HTML(response.body).css("#flash .alert[role=alert]")
      expect(banners.map { |banner| banner.text.strip }).to eq(["Le projet a été révoqué."])
      expect(banners.first[:class]).to include("alert-warning")
    end

    ["In progress", "Awarded", "Revoked"].each do |status|
      it "does not revoke a #{status} item or re-send the email" do
        item = order_item_for(buyer, status: status)
        content_sign_in_as(:staff)
        ActionMailer::Base.deliveries.clear
        post revoke_project_proficient_projects_path, params: { oi_id: item.id, order_item: { admin_comments: "again" } }
        expect(item.reload.status).to eq(status)
        expect(item.admin_comments).to be_blank
        expect(flash[:alert]).to eq("That submission is no longer waiting for approval; it may already have been approved or revoked.")
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
      end
    end

    it "says why a revoke could not be saved: nothing is written and no mail is sent" do
      oi.files.attach(content_pdf_upload)
      oi.quantity = 0
      oi.save!(validate: false)
      stored_files = oi.files.blobs.map(&:id)
      content_sign_in_as(:admin)
      ActionMailer::Base.deliveries.clear
      post revoke_project_proficient_projects_path,
           params: { oi_id: oi.id, order_item: { admin_comments: "x" } }
      expect(flash[:alert]).to start_with("The submission could not be revoked: Quantity")
      oi.reload
      expect(oi.status).to eq("Waiting for approval")
      expect(oi.admin_comments).to be_blank
      expect(oi.files.blobs.map(&:id)).to eq(stored_files)
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "revoking twice sends one email" do
      content_sign_in_as(:admin)
      ActionMailer::Base.deliveries.clear
      2.times { post revoke_project_proficient_projects_path, params: { oi_id: oi.id, order_item: { admin_comments: "x" } } }
      expect(oi.reload.status).to eq("Revoked")
      expect(ActionMailer::Base.deliveries.size).to eq(1)
    end

    it "flashes an error for an unknown item" do
      content_sign_in_as(:admin)
      post revoke_project_proficient_projects_path, params: { oi_id: 0, order_item: { admin_comments: "x" } }
      expect(flash[:alert]).to eq("That project submission was not found. It may have been removed.")
    end
  end

  describe "modal + badge helpers" do
    it "proficient_project_modal renders without a layout for any signed-in user, even without an order" do
      content_sign_in_as(:regular)
      get proficient_project_proficient_project_modal_path(project)
      # storefront preview for unbought projects (user decision 2026-10-26)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<html")
    end

    it "generate_acquired_badge answers plain text" do
      content_sign_in_as(:regular)
      get generate_acquired_badge_proficient_projects_path, params: { training_id: training.id, level: "Advanced" }
      expect(response.body).to eq("#{training.name_en} - Advanced")
      get generate_acquired_badge_proficient_projects_path, params: { training_id: 0, level: "Advanced" }
      expect(response.body).to eq("No badges will be acquired")
    end

    it "has no join_development_program route of its own (joining is POST /development_programs/join_development_program)" do
      user = content_sign_in_as(:regular)
      get "/proficient_projects/join_development_program"
      expect(response).to have_http_status(:not_found)
      expect(user.programs.count).to eq(0)
    end

    it "join_development_program (POST, development_programs) creates a Program row once, then alerts" do
      user = content_sign_in_as(:regular)
      expect { post join_development_program_development_programs_path }.to change { user.programs.count }.by(1)
      expect(response).to redirect_to(development_programs_path)
      expect(flash[:notice]).to eq("You've joined the Development Program")
      expect { post join_development_program_development_programs_path }.not_to change(Program, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You already joined the Program. You can already access it!")
    end
  end

  def project_path_for(pp)
    proficient_project_path(pp)
  end
end
