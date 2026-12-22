# frozen_string_literal: true

require "rails_helper"

# Editing a service or an option on the job order settings page keeps the old row: it is marked deleted and renamed
# "<name> (copy <unix time>)", and the edit is saved as a new row. Tasks, task options and quotes keep pointing at the
# old row, so an order made before the edit keeps the prices it was made with. Editing a service group changes the
# group itself. Deleting any of these rows only marks it deleted.
RSpec.describe "Admin job settings versions",
  type: :request,
  mutant_expression: [
    "Admin::JobServicesController*",
    "Admin::JobOptionsController*",
    "Admin::JobServiceGroupsController*",
  ] do
  let(:job_type) { create(:job_type) }
  let(:group) { create(:job_service_group, job_type: job_type, name: "PLA") }
  let(:order) { create(:job_order) }
  let(:task) { order.job_tasks.create!(title: "Task #1", job_type: job_type) }
  let(:now) { Time.zone.local(2026, 11, 17, 10, 0, 0) }

  before do
    sign_in_as(:admin)
    travel_to(now)
  end

  describe "editing a service",
    mutant_expression: [
      "Admin::JobServicesController#update",
      "Admin::JobServicesController#destroy",
    ] do
    let!(:service) { create(:job_service, job_service_group: group, name: "PLA white", internal_price: 10, external_price: 15) }

    before { task.update_columns(job_service_id: service.id) }

    it "keeps the old service, renamed and deleted, and saves the edit as a new service" do
      expect do
        patch admin_job_service_path(service), params: { job_service: { name: "PLA black", internal_price: "12" } }
      end.to change(JobService, :count).by(1)

      expect(response).to redirect_to(settings_job_orders_path)
      expect(flash[:notice]).to eq("The Service has been updated")
      expect(service.reload).to have_attributes(name: "PLA white (copy #{now.to_i})", is_deleted: true, internal_price: 10)
      copy = JobService.order(:id).last
      expect(copy).to have_attributes(name: "PLA black", internal_price: 12, external_price: 15, job_service_group_id: group.id,
                                      is_deleted: false)
      expect(task.reload.job_service_id).to eq(service.id)
    end

    it "only marks the service deleted on a delete" do
      expect { delete admin_job_service_path(service) }.not_to change(JobService, :count)
      expect(service.reload).to have_attributes(name: "PLA white", is_deleted: true)
    end
  end

  describe "editing an option",
    mutant_expression: [
      "Admin::JobOptionsController#update",
      "Admin::JobOptionsController#destroy",
    ] do
    let!(:option) { create(:job_option, name: "Expedited", fee: 5, job_types: [job_type]) }
    let!(:task_option) { task.job_task_options.create!(job_option: option) }

    it "keeps the old option, renamed and deleted, and saves the edit as a new option with the posted job types" do
      expect do
        patch admin_job_option_path(option), params: { job_option: { name: "Rush", fee: "7", job_type_ids: [job_type.id] } }
      end.to change(JobOption, :count).by(1)

      expect(flash[:notice]).to eq("The option has been updated")
      expect(option.reload).to have_attributes(name: "Expedited (copy #{now.to_i})", is_deleted: true, fee: 5)
      expect(option.job_types).to eq([job_type])
      copy = JobOption.order(:id).last
      expect(copy).to have_attributes(name: "Rush", fee: 7, is_deleted: false)
      expect(copy.job_types).to eq([job_type])
      expect(task_option.reload.job_option_id).to eq(option.id)
    end

    it "gives the new option only the job types that were posted" do
      patch admin_job_option_path(option), params: { job_option: { name: "Rush" } }
      expect(JobOption.order(:id).last.job_types).to be_empty
      expect(option.reload.job_types).to eq([job_type])
    end

    it "only marks the option deleted on a delete" do
      expect { delete admin_job_option_path(option) }.not_to change(JobOption, :count)
      expect(option.reload).to have_attributes(name: "Expedited", is_deleted: true)
    end
  end

  describe "editing a service group",
    mutant_expression: [
      "Admin::JobServiceGroupsController#update",
      "Admin::JobServiceGroupsController#destroy",
    ] do
    it "changes the group in place when it has no services" do
      group
      expect do
        patch admin_job_service_group_path(group), params: { job_service_group: { name: "PLA+", description: "Plus" } }
      end.not_to change(JobServiceGroup, :count)

      expect(response).to redirect_to(settings_job_orders_path)
      expect(flash[:notice]).to eq("The Service Group has been updated")
      expect(group.reload).to have_attributes(name: "PLA+", description: "Plus", job_type_id: job_type.id, is_deleted: false)
    end

    it "changes the group in place and keeps its services and the tasks that use them" do
      service = create(:job_service, job_service_group: group, name: "PLA white")
      task.update_columns(job_service_id: service.id)

      expect do
        patch admin_job_service_group_path(group), params: { job_service_group: { name: "PLA+", multiple: "1" } }
      end.not_to(change { [JobServiceGroup.count, JobService.count] })

      expect(response).to redirect_to(settings_job_orders_path)
      expect(group.reload).to have_attributes(name: "PLA+", multiple: true, is_deleted: false)
      expect(service.reload).to have_attributes(name: "PLA white", job_service_group_id: group.id, is_deleted: false)
      expect(task.reload.job_service).to eq(service)
      expect(task.job_service.job_service_group).to eq(group)
    end

    it "keeps the group unchanged when the new name is blank" do
      group
      patch admin_job_service_group_path(group), params: { job_service_group: { name: "" } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(group.reload).to have_attributes(name: "PLA", is_deleted: false)
    end

    describe "moving a group to another job type", mutant_expression: "Admin::JobServiceGroupsController#update" do
      let(:other_type) { create(:job_type) }
      let!(:service) { create(:job_service, job_service_group: group, name: "PLA white") }

      it "refuses the move and saves nothing while a task uses one of the group's services" do
        task.update_columns(job_service_id: service.id)

        patch admin_job_service_group_path(group), params: { job_service_group: { name: "PLA+", job_type_id: other_type.id } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(Nokogiri::HTML(response.body).css("#error_explanation li").map(&:text))
          .to eq(["Job type cannot change while tasks use this group's services. Create a new group for the other " \
                  "job type instead."])
        expect(group.reload).to have_attributes(name: "PLA", job_type_id: job_type.id)
      end

      it "moves the group when no task uses its services" do
        patch admin_job_service_group_path(group), params: { job_service_group: { job_type_id: other_type.id } }

        expect(flash[:notice]).to eq("The Service Group has been updated")
        expect(group.reload.job_type_id).to eq(other_type.id)
        expect(service.reload.job_service_group_id).to eq(group.id)
      end

      it "still saves other edits of a group a task uses" do
        task.update_columns(job_service_id: service.id)

        patch admin_job_service_group_path(group),
              params: { job_service_group: { name: "PLA+", description: "Plus", job_type_id: job_type.id } }

        expect(flash[:notice]).to eq("The Service Group has been updated")
        expect(group.reload).to have_attributes(name: "PLA+", description: "Plus", job_type_id: job_type.id)
      end

      it "gives the refusal in French" do
        task.update_columns(job_service_id: service.id)
        group.job_type_id = other_type.id

        I18n.with_locale(:fr) { group.valid? }
        expect(I18n.with_locale(:fr) { group.errors.full_messages })
          .to eq(["Type de commande ne peut pas changer tant que des tâches utilisent les services de ce groupe. " \
                  "Créez plutôt un nouveau groupe pour l'autre type de commande."])
      end
    end

    it "only marks the group deleted on a delete" do
      group
      expect { delete admin_job_service_group_path(group) }.not_to change(JobServiceGroup, :count)
      expect(group.reload).to have_attributes(name: "PLA", is_deleted: true)
    end
  end
end
