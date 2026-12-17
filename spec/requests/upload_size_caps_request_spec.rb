# frozen_string_literal: true

require "rails_helper"

# What a person sees when an upload is over the size cap of its kind, one request per controller family. Blob
# sizes are set by stub, so no big file is written. Each refusal is a normal page or redirect with the
# too-large message, never a 500.
RSpec.describe "Upload size caps on forms", type: :request do
  include ContentSpecHelpers

  def over(cap)
    allow_any_instance_of(ActiveStorage::Blob).to receive(:byte_size).and_return(cap + 1)
  end

  def mp4_upload
    content_named_upload("demo.mp4", content: "\x00\x00\x00\x18ftypmp42".b + ("\x00" * 40), type: "video/mp4")
  end

  let(:training) { create(:training) }
  let(:png) do
    content_named_upload("plan.png", content: "\x89PNG\r\n\x1a\n".b + ("\x00" * 40), type: "image/png")
  end
  let(:pdf) { content_named_upload("brief.pdf", content: "%PDF-1.4\n%%EOF\n", type: "application/pdf") }

  describe "exam questions" do
    let(:params) do
      { question: { description: "New question?", level: "Intermediate", images: [png],
                    training_ids: [training.id.to_s],
                    answers_attributes: { "0" => { description: "first", correct: "false" },
                                          "1" => { description: "second", correct: "true" } } } }
    end

    before { log_in!(create(:user, :admin)) }

    it "re-renders the new question form with the message and creates nothing" do
      over(SniffedUploadValidation::IMAGE_MAX_SIZE)
      expect { post questions_path, params: params }.not_to change(Question, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("plan.png is too large")
    end

    it "creates the question with an image under the cap" do
      expect { post questions_path, params: params }.to change(Question, :count).by(1)
      expect(Question.order(:id).last.images.count).to eq(1)
    end
  end

  describe "Design Day floorplans" do
    let(:params) { { design_day: { day: "2026-03-14", sheet_key: "KEY123", floorplans: [png] } } }

    before { sign_in_as(:admin) }

    it "re-renders the form with the failed-save alert and stores no floorplan" do
      over(SniffedUploadValidation::IMAGE_MAX_SIZE)
      patch "/admin/design_day", params: params
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Failed to update configuration")
      expect(DesignDay.current.floorplans).not_to be_attached
    end
  end

  describe "learning modules" do
    let!(:learning_module) { create(:learning_module, training: training) }

    before { sign_in_as(:admin) }

    it "re-renders the edit form naming the file when a video is over 1 GB" do
      over(SniffedUploadValidation::VIDEO_MAX_SIZE)
      patch learning_area_path(learning_module), params: { learning_module: { videos: [mp4_upload] } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("demo.mp4 is too large")
      expect(learning_module.reload.videos).not_to be_attached
    end

    it "re-renders the edit form naming the file when a project file is over 200 MB" do
      over(SniffedUploadValidation::DOCUMENT_MAX_SIZE)
      patch learning_area_path(learning_module), params: { learning_module: { project_files: [pdf] } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("brief.pdf is too large")
      expect(learning_module.reload.project_files).not_to be_attached
    end
  end

  describe "job orders" do
    let(:owner) { create(:user, :regular_user) }

    before do
      seed_job_statuses!
      seed_job_types!
      log_in!(owner)
    end

    it "shows the message on the new-order form and creates no order" do
      over(SniffedUploadValidation::DOCUMENT_MAX_SIZE)
      expect { post job_orders_path, params: { job_order: { user_files: [pdf] }, redirect_step: "1" } }
        .not_to change(JobOrder, :count)
      expect(response.body).to include("brief.pdf is too large")
    end

    it "sends a wizard step with a file over 200 MB back to the step with the message" do
      order = make_job_order!(owner: owner, status_key: :draft)
      task = order.job_tasks.create!(title: "Task #1")
      over(SniffedUploadValidation::DOCUMENT_MAX_SIZE)
      patch job_order_job_task_path(order, task), params: { step: "2", job_task: { user_files: [pdf] } }
      expect(response).to redirect_to(edit_job_order_job_task_path(order, task, step: 2))
      expect(flash[:alert]).to include("brief.pdf is too large")
      expect(task.reload.user_files).to be_empty
    end
  end

  describe "key certifications" do
    let(:owner) { create(:user, :staff) }
    let!(:key_cert) { create(:key_certification, user_id: owner.id) }

    it "answers 422 with the message and keeps the slot empty" do
      log_in!(owner)
      over(SniffedUploadValidation::DOCUMENT_MAX_SIZE)
      patch key_certification_path(key_cert, format: :json), params: { "pdf_file_1" => pdf }
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)["message"]).to include("brief.pdf is too large")
      expect(key_cert.reload.pdf_file_1).not_to be_attached
    end
  end
end
