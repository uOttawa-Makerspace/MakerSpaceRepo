# frozen_string_literal: true

require "rails_helper"

# The forms that create a record pointing at a parent (a required training, a service group's job type, a video's
# project or module) answer a missing parent with the same full sentence in English and French, whether the
# models check the parent itself or its id.
RSpec.describe "Messages for a missing parent", type: :request,
  mutant_expression: ["RequireTrainingsController*", "Admin::JobServiceGroupsController*", "VideosController*"] do
  include ContentSpecHelpers

  describe "a required training with no training" do
    let(:task) { create(:volunteer_task) }

    before { content_sign_in_as(:admin) }

    {
      "en" => "The required training was not added to this volunteer task. Training A training must be selected",
      "fr" => "La formation requise n'a pas été ajoutée à cette tâche de bénévolat. " \
              "Training Une formation doit être sélectionnée"
    }.each do |locale, message|
      it "says a training must be selected (#{locale})" do
        params = { require_training: { volunteer_task_id: task.id, training_id: "" }, locale: locale }
        expect { post require_trainings_path, params: params }.not_to change(RequireTraining, :count)
        expect(flash[:alert]).to eq(message)
      end
    end
  end

  describe "a service group with no job type" do
    let(:group) { create(:job_service_group) }

    before { sign_in_as(:admin) }

    {
      "en" => ["The service group was not created. Job type This field is required.",
               "The service group was not updated. Job type This field is required."],
      "fr" => ["Le groupe de services n'a pas été créé. Type de commande Ce champ est requis.",
               "Le groupe de services n'a pas été modifié. Type de commande Ce champ est requis."]
    }.each do |locale, (created, updated)|
      it "says the job type is required on create (#{locale})" do
        params = { job_service_group: { name: "Group", job_type_id: "" }, locale: locale }
        expect { post admin_job_service_groups_path, params: params }.not_to change(JobServiceGroup, :count)
        expect(flash[:alert]).to eq(created)
      end

      it "says the job type is required on update and keeps the old one (#{locale})" do
        patch admin_job_service_group_path(group), params: { job_service_group: { job_type_id: "" }, locale: locale }
        expect(flash[:alert]).to eq(updated)
        expect(group.reload.job_type_id).to be_present
      end
    end

    # Job types are never deleted through the site, so only a hand-made request names one that does not exist.
    it "says the job type is required when the one given does not exist" do
      missing_id = create(:job_type).tap(&:destroy!).id
      expect do
        post admin_job_service_groups_path, params: { job_service_group: { name: "Group", job_type_id: missing_id } }
      end.not_to change(JobServiceGroup, :count)
      expect(flash[:alert]).to eq("The service group was not created. Job type This field is required.")
    end
  end

  describe "a video with no project or module, or both" do
    let(:project) { create(:proficient_project) }
    let(:mod) { create(:learning_module) }

    before { content_sign_in_as(:admin) }

    def post_video(locale, **parents)
      post videos_path, params: { video: { video: [FilesTestHelper.mp4], **parents }, locale: locale }
    end

    {
      "en" => "The video was not uploaded. A video belongs to either a proficient project or a learning module",
      "fr" => "La vidéo n'a pas été téléversée. " \
              "A video belongs to either a proficient project or a learning module"
    }.each do |locale, message|
      it "says a video belongs to one parent when it has none (#{locale})" do
        expect { post_video(locale) }.not_to change(Video, :count)
        expect(flash[:alert]).to eq(message)
      end

      it "says a video belongs to one parent when it has both (#{locale})" do
        both = { proficient_project_id: project.id, learning_module_id: mod.id }
        expect { post_video(locale, **both) }.not_to change(Video, :count)
        expect(flash[:alert]).to eq(message)
      end
    end
  end
end
