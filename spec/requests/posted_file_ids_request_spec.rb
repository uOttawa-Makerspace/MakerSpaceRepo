# frozen_string_literal: true

require "rails_helper"

# A form may post the id of a stored file instead of the file itself: a direct upload, or a file the edit form
# posts back. A form attaches only files uploaded for it, so such an id is taken only for a new upload or a file the
# record already has. Any other is answered like an id that cannot be read, and nothing is saved.
RSpec.describe "Posted file ids", type: :request,
  mutant_expression: ["PostedBlobLookup*", "BlobOwners#open_to?", "BlobOwners#new_upload?",
                      "ApplicationController#unusable_upload"] do
  let(:user) { create(:user, :regular_user) }
  let(:author) { create(:user, :regular_user) }
  let(:message) { I18n.t("errors.generic.unprocessable") }

  before { log_in!(user) }

  def new_upload(name = "avatar.png", type = "image/png")
    ActiveStorage::Blob.create_and_upload!(io: File.open(Rails.root.join("spec/support/assets", name)),
                                           filename: name, content_type: type)
  end

  def image_upload(name) = fixture_file_upload(Rails.root.join("spec/support/assets", name), "image/png")

  # A stored file that is already in use.
  def stored_file(name = "avatar.png", type = "image/png")
    record = create(:project_proposal, user: author)
    record.project_files.attach(io: File.open(Rails.root.join("spec/support/assets", name)),
                                filename: name, content_type: type)
    record.project_files.first.blob
  end

  def holders(blob) = ActiveStorage::Attachment.where(blob: blob).order(:id).pluck(:record_type, :record_id, :name)

  # The stored file as the database has it.
  def state(blob) = [holders(blob), blob.reload.filename.to_s]

  # The request is refused with the message and changes nothing.
  def expect_refused(blob, &request)
    before = state(blob)

    expect(&request).not_to change(ActiveStorage::Attachment, :count)

    expect_message
    expect(state(blob)).to eq(before)
  end

  def expect_message
    expect(response).to have_http_status(:see_other)
    expect(flash[:alert]).to eq(message)
  end

  def project_params(**attributes)
    { repository: { title: "Lamp", description: "A lamp", share_type: "public", **attributes } }
  end

  def project_photo(id) = { photos_attributes: { "0" => { image: id } } }

  describe "a new project" do
    def post_project(**attributes)
      post repositories_path(user_username: user.username), params: project_params(**attributes)
    end

    it "takes no stored photo id but a new upload" do
      blob = stored_file

      expect_refused(blob) { post_project(**project_photo(blob.signed_id)) }
      expect(Repository.where(user_id: user.id)).to be_empty
    end

    it "takes no stored file id but a new upload" do
      blob = stored_file("RepoFile1.pdf", "application/pdf")

      expect_refused(blob) do
        post_project(photos_attributes: { "0" => { image: image_upload("test.png") } },
                     repo_files_attributes: { "0" => { file: blob.signed_id } })
      end
      expect(Repository.where(user_id: user.id)).to be_empty
    end

    it "takes a new upload" do
      blob = new_upload

      post_project(**project_photo(blob.signed_id))

      expect(Repository.find_by!(user_id: user.id).photos.sole.image.blob).to eq(blob)
    end

    it "answers an id that cannot be read the same way" do
      expect { post_project(**project_photo("not-an-id")) }.not_to change(Repository, :count)

      expect(response).to have_http_status(:see_other)
      expect(flash[:alert]).to eq(message)
    end

    it "goes back to the form that sent it" do
      post repositories_path(user_username: user.username),
           params: project_params(**project_photo("not-an-id")),
           headers: { "HTTP_REFERER" => new_repository_url(user.username) }

      expect(response).to redirect_to(new_repository_url(user.username))
    end

    it "answers in the language of the page" do
      patch locale_path, params: { locale: "fr" }
      post_project(**project_photo("not-an-id"))

      expect(flash[:alert]).to eq(I18n.t("errors.generic.unprocessable", locale: :fr))
    end

    it "answers a JSON request with the message" do
      post repositories_path(user_username: user.username, format: :json),
           params: project_params(**project_photo("not-an-id"))

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to eq(message)
      expect(response.parsed_body["reference"]).to be_present
    end
  end

  # A posted back photo reads its stored file one row at a time (ActiveStorage's assignment), which Bullet reports.
  describe "a project edit", :skip_bullet do
    let(:project) { create(:repository, :with_repo_files, owner: user, users: [user]).reload }

    def edit_project(**attributes)
      patch repository_path(user.username, project.slug), params: project_params(title: project.title, **attributes)
    end

    it "takes no stored photo id but the one a photo has, for a new or an existing photo" do
      blob = stored_file
      photo = project.photos.first

      expect_refused(blob) { edit_project(**project_photo(blob.signed_id)) }
      expect_refused(blob) { edit_project(photos_attributes: { "0" => { id: photo.id, image: blob.signed_id } }) }
    end

    it "keeps the files the form posts back" do
      photo = project.photos.first
      file = project.repo_files.first

      expect do
        edit_project(photos_attributes: { "0" => { id: photo.id, image: photo.image.signed_id } },
                     repo_files_attributes: { "0" => { id: file.id, file: file.file.signed_id } })
      end.not_to change(ActiveStorage::Attachment, :count)

      expect(response).to have_http_status(:found)
      expect(response.location).to end_with(project.slug)
    end

    it "takes for a photo only the file that photo has" do
      first, second = project.photos.to_a

      expect_refused(second.image.blob) do
        edit_project(photos_attributes: { "0" => { id: first.id, image: second.image.signed_id } })
      end
    end
  end

  describe "the account photo" do
    def post_avatar(id) = patch(user_path(user.username), params: { user: { avatar: id } })

    it "takes no stored id but a new upload" do
      blob = stored_file

      expect_refused(blob) { post_avatar(blob.signed_id) }
      expect(user.reload.avatar).not_to be_attached
    end

    it "takes a new upload, and the same id again" do
      blob = new_upload

      2.times { post_avatar(blob.signed_id) }

      expect(response).to redirect_to(settings_profile_path)
      expect(user.reload.avatar.blob).to eq(blob)
      expect(holders(blob)).to eq([["User", user.id, "avatar"]])
    end
  end

  describe "a proposal", mutant_expression: "ProjectProposalsController*" do
    let(:fields) do
      { title: "New Idea", description: "d", username: "Ann", email: "ann@example.com", client: "ACME",
        client_type: "Individual / Individuel", client_interest: "Low", client_background: "none",
        supervisor_background: "none", equipments: "n/a", project_cost: 10 }
    end
    let(:proposal) { create(:project_proposal, :with_repo_files, user: user) }

    def post_proposal(**files) = post(project_proposals_path, params: { project_proposal: fields.merge(files) })

    def edit_proposal(**files)
      patch project_proposal_path(proposal), params: { project_proposal: { title: "Changed", **files } }
    end

    # A refused photo is answered with the form and its own message, as an unreadable photo is.
    def expect_form_refused(blob, &request)
      before = state(blob)

      expect(&request).not_to change(ActiveStorage::Attachment, :count)

      expect_photo_message
      expect(state(blob)).to eq(before)
    end

    def expect_photo_message
      expect(response).to have_http_status(:unprocessable_content)
      expect(CGI.unescapeHTML(response.body))
        .to include(I18n.t("activerecord.errors.models.project_proposal.attributes.photos.unreadable"))
    end

    it "shows the form again for a stored photo id, new or edited" do
      blob = stored_file
      proposal

      expect_form_refused(blob) { post_proposal(photos: [blob.signed_id]) }
      expect_form_refused(blob) { edit_proposal(photos: ["", blob.signed_id]) }
      expect(proposal.reload.title).not_to eq("Changed")
    end

    it "takes no stored project file id but its own, new or edited" do
      blob = stored_file("RepoFile1.pdf", "application/pdf")
      proposal

      expect_refused(blob) { post_proposal(project_files: [blob.signed_id]) }
      expect_refused(blob) { edit_proposal(project_files: ["", blob.signed_id]) }
      expect(proposal.reload.title).not_to eq("Changed")
    end

    it "keeps its own files posted back" do
      photo = proposal.photos.first.blob
      file = proposal.project_files.first.blob

      edit_proposal(photos: ["", photo.signed_id], project_files: ["", file.signed_id])

      expect(response).to redirect_to(project_proposal_path(proposal.reload))
      expect([proposal.photos.sole.blob, proposal.project_files.sole.blob]).to eq([photo, file])
    end

    it "shows the form again for the id of a removed file" do
      id = new_upload.tap(&:purge).signed_id

      post_proposal(photos: [id])

      expect(response).to have_http_status(:unprocessable_content)
      expect(ProjectProposal.where(title: "New Idea")).to be_empty
    end

    it "takes new uploads" do
      photo = new_upload
      file = new_upload("RepoFile1.pdf", "application/pdf")

      post_proposal(photos: [photo.signed_id], project_files: [file.signed_id])

      created = ProjectProposal.find_by!(title: "New Idea")
      expect([created.photos.sole.blob, created.project_files.sole.blob]).to eq([photo, file])
    end
  end

  describe "a make" do
    let(:project) { create(:repository, owner: author, users: [author]) }

    def post_make(id)
      post makes_create_path(author.username, project.id),
           params: { repository: { title: "My make", description: "Made it", **project_photo(id) } }
    end

    it "takes no stored photo id but a new upload" do
      blob = stored_file
      project

      expect_refused(blob) { post_make(blob.signed_id) }
      expect(project.makes).to be_empty
    end

    it "takes a new upload" do
      blob = new_upload

      post_make(blob.signed_id)

      expect(project.makes.sole.photos.sole.image.blob).to eq(blob)
    end
  end

  describe "a job order" do
    before do
      seed_job_statuses!
      seed_job_order_message!
      seed_job_types!
    end

    let(:order) { make_job_order!(owner: user) }
    let(:task) { order.job_tasks.create!(title: "Task #1", job_type: JobType.find_by!(name: "3D Print")) }
    let(:model) { new_upload("test.stl", "model/x.stl-binary") }

    def post_order(id) = post(job_orders_path, params: { job_order: { user_files: [id] }, redirect_step: "1" })

    def post_task(**attributes)
      patch job_order_job_task_path(order, task), params: { step: 2, job_task: attributes }
    end

    it "takes no stored file id but a new upload, on a new order, a task or a task option" do
      blob = stored_file
      option = JobOption.create!(name: "Paint", fee: 1, need_files: true)
      option.job_types << task.job_type

      expect_refused(blob) { post_order(blob.signed_id) }
      expect_refused(blob) { post_task(user_files: [blob.signed_id]) }
      expect_refused(blob) do
        post_task(job_task_options_attributes: [{ job_option_id: option.id, option_file: blob.signed_id }])
      end
    end

    it "takes a new upload, and keeps it when the form posts it back" do
      2.times { post_task(user_files: [model.signed_id]) }

      expect(response).to redirect_to(edit_job_order_job_task_path(order, task, step: 3))
      expect(task.reload.user_files.map(&:blob)).to eq([model])
    end

    it "keeps a file that a copy of the order has too" do
      task.user_files.attach(model)
      create(:job_order, user: user).user_files.attach(model)

      expect { post_task(user_files: [model.signed_id]) }.not_to change(ActiveStorage::Attachment, :count)

      expect(response).to redirect_to(edit_job_order_job_task_path(order, task, step: 3))
    end

    # The task's form open in two tabs: one removes the file, which is then purged, and the other posts its id.
    it "answers the id of a purged file with the message" do
      task.user_files.attach(model)
      id = model.signed_id
      perform_enqueued_jobs { post_task(user_files: [""]) }
      expect(ActiveStorage::Blob.where(id: model.id)).to be_empty

      post_task(user_files: [id])

      expect_message
      expect(task.reload.user_files).not_to be_attached
    end
  end

  describe "a quote" do
    let(:user) { create(:user, :staff) }
    let(:order) { make_job_order!(owner: author, status_key: :staff_approval) }
    let(:task) { order.job_tasks.create!(title: "Task #1", job_type: JobType.find_by!(name: "3D Print")) }

    before do
      seed_job_statuses!
      seed_job_order_message!
      seed_job_types!
    end

    def quote(staff_file)
      patch_quote order, { :approved => "true", "job_task_quote_price_#{task.id}" => "10",
                           "task_#{task.id}_service_qty" => "1", "task_#{task.id}_service_price" => "3",
                           "task_#{task.id}_staff_files" => [staff_file] }
    end

    it "takes no stored staff file id but a new upload: nothing is quoted or mailed" do
      blob = stored_file("RepoFile1.pdf", "application/pdf")
      statuses = order.job_order_statuses.pluck(:id)

      perform_enqueued_jobs { expect_refused(blob) { quote(blob.signed_id) } }

      expect(task.reload.job_task_quote).to be_nil
      expect(order.reload.job_order_statuses.pluck(:id)).to eq(statuses)
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "takes a new upload as a staff file" do
      blob = new_upload("RepoFile1.pdf", "application/pdf")

      quote(blob.signed_id)

      expect(task.reload.staff_files.map(&:blob)).to eq([blob])
    end
  end

  describe "a proficient project's files" do
    let(:user) { create(:user, :admin) }
    let(:training) { create(:training) }
    let(:blob) { stored_file("RepoFile1.pdf", "application/pdf") }
    let(:fields) { { title: "Lathe basics", description: "d", training_id: training.id, level: "Beginner", cc: 5 } }

    it "stores no project when a new one posts a stored file id" do
      expect_refused(blob) do
        post proficient_projects_path, params: { proficient_project: fields, files: [blob.signed_id] }
      end
      expect(ProficientProject.where(title: "Lathe basics")).to be_empty
    end

    it "changes nothing when an edit posts a stored file id" do
      project = create(:proficient_project, training: training, title: "Cool widget")

      expect_refused(blob) do
        patch proficient_project_path(project), params: { proficient_project: fields, files: [blob.signed_id] }
      end
      expect(project.reload.title).to eq("Cool widget")
    end
  end

  # A new upload is a file nothing holds that was uploaded within the last 24 hours.
  describe "an upload that nothing holds" do
    def post_avatar(id) = patch(user_path(user.username), params: { user: { avatar: id } })

    it "is not taken once it is more than a day old" do
      blob = travel_to(25.hours.ago) { new_upload }

      expect_refused(blob) { post_avatar(blob.signed_id) }
    end

    it "is taken an hour after it was uploaded" do
      blob = travel_to(1.hour.ago) { new_upload }

      post_avatar(blob.signed_id)

      expect(user.reload.avatar.blob).to eq(blob)
    end

    # No job has run.
    it "is not taken when it is an older file that a project no longer has", :skip_bullet do
      project = travel_to(2.days.ago) { create(:repository, :with_repo_files, owner: user, users: [user]).reload }
      photo = project.photos.first
      blob = photo.image.blob
      patch repository_path(user.username, project.slug),
            params: project_params(title: project.title, photos_attributes: { "0" => { id: photo.id, _destroy: "1" } })
      expect(holders(blob)).to be_empty

      expect_refused(blob) { post_avatar(blob.signed_id) }
    end
  end

  describe "a sign-up" do
    it "takes no stored account photo id but a new upload" do
      delete perform_logout_path
      blob = stored_file

      expect_refused(blob) do
        post users_path, params: { user: attributes_for(:user, :regular_user).slice(:name, :username, :email)
          .merge(password: "asa32A353#", avatar: blob.signed_id) }
      end
    end
  end

  describe "a project submission" do
    let(:project) { create(:proficient_project) }
    let!(:item) do
      create(:order_item, order: create(:order, :completed, user_id: user.id), proficient_project: project)
    end

    def submit(id)
      put complete_project_proficient_projects_path,
          params: { id: project.id, order_item: { user_comments: "Done", files: [id] } }
    end

    it "takes no stored file id but a new upload" do
      blob = stored_file("RepoFile1.pdf", "application/pdf")

      expect_refused(blob) { submit(blob.signed_id) }
      expect(item.reload.status).to eq("In progress")
    end

    it "keeps the first submission when the form is sent again" do
      blob = new_upload("RepoFile1.pdf", "application/pdf")
      submit(blob.signed_id)

      expect { submit(blob.signed_id) }.not_to change(ActiveStorage::Attachment, :count)

      expect(flash[:alert]).to eq(I18n.t("errors.shop.projects.not_in_progress"))
      expect(item.reload.files.map(&:blob)).to eq([blob])
    end
  end

  describe "the admin's forms" do
    let(:user) { create(:user, :admin) }

    def post_module(fields) = post(learning_area_index_path, params: { learning_module: fields })

    def module_files(learning_module)
      learning_module.reload
      [learning_module.photos.map(&:blob), learning_module.videos.map(&:blob), learning_module.scorm_package.blob]
    end

    it "takes no stored file id for a new learning module" do
      blob = stored_file
      fields = { title: "Soldering", level: "Beginner", training_id: create(:training).id }

      %i[photos project_files videos].each do |name|
        expect_refused(blob) { post_module(fields.merge(name => [blob.signed_id])) }
      end
      expect_refused(blob) { post_module(fields.merge(scorm_package: blob.signed_id)) }
      expect(LearningModule.where(title: "Soldering")).to be_empty
    end

    it "keeps the learning module files the edit form posts back" do
      learning_module = create(:learning_module)
      learning_module.photos.attach(new_upload)
      learning_module.videos.attach(new_upload("1sec.mp4", "video/mp4"))
      learning_module.scorm_package.attach(new_upload("test.png"))
      before = module_files(learning_module)

      patch learning_area_path(learning_module), params: { learning_module: {
        title: "Renamed", photos: before[0].map(&:signed_id), videos: before[1].map(&:signed_id),
        scorm_package: before[2].signed_id
      } }

      expect(response).to redirect_to(learning_area_path(learning_module))
      expect(module_files(learning_module)).to eq(before)
    end

    it "takes no stored picture id for a new question" do
      blob = stored_file

      expect_refused(blob) do
        post questions_path,
             params: { question: { description: "Which?", level: "Beginner", images: [blob.signed_id] } }
      end
    end

    it "takes no stored floor plan id but a new upload" do
      blob = stored_file
      DesignDay.instance

      expect_refused(blob) do
        patch admin_design_day_path, params: { design_day: { sheet_key: "K", floorplans: [blob.signed_id] } }
      end
    ensure
      DesignDay.unscoped.find_each(&:destroy)
    end
  end

  describe "a key certification" do
    let(:user) { create(:user, :regular_user).tap { |u| Program.create!(user: u, program_type: Program::TEAMS) } }
    let(:certification) { create(:key_certification, user: user) }

    it "takes no stored file id but a new upload" do
      blob = stored_file("RepoFile1.pdf", "application/pdf")

      expect_refused(blob) { patch key_certification_path(certification), params: { "pdf_file_1" => blob.signed_id } }
    end
  end

  # The same request sent again: a reload of the answer, or a repeated request. (Back uploads the file again, so it
  # posts a new id.)
  describe "a new upload sent twice" do
    let(:user) { create(:user, :admin) }
    let(:video) { new_upload("1sec.mp4", "video/mp4") }

    it "stays with the first record and saves nothing more" do
      params = { video: { learning_module_id: create(:learning_module).id, video: [video.signed_id] } }
      post videos_path, params: params
      first = Video.sole

      expect_refused(video) { post videos_path, params: params }

      expect(Video.sole).to eq(first)
      expect(first.video.map(&:blob)).to eq([video])
    end
  end
end
