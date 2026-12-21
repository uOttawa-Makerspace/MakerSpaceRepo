# frozen_string_literal: true

require "rails_helper"

# The wizard's custom service ("Enter custom settings" in a group that offers a text field). When the task is already
# on a user-created service in that group that no other task uses, the typed name renames it in place; otherwise the
# task gets a new user-created service, recorded against the order in job_services.job_order_id. The legacy
# job_orders_services join table is neither read nor written, so a legacy order's join rows rename no other task.
# The groups mirror the production 3D Print groups: PLA (listed services plus a custom option) and Other (custom only).
RSpec.describe "Job task custom service", type: :request,
  mutant_expression: ["JobTasksController*", "JobOrdersController*"] do
  let(:owner) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }
  let(:print_type) { JobType.find_or_create_by!(name: "3D Print") { |t| t.description = "Submit a file to be 3D Printed" } }
  let!(:pla) { create(:job_service_group, job_type: print_type, name: "PLA", text_field: :option) }
  let!(:other) { create(:job_service_group, job_type: print_type, name: "Other", text_field: :true) }
  let(:order) { make_job_order!(owner: owner) }
  let!(:first_task) { order.job_tasks.create!(title: "Task #1", job_type: print_type) }
  let!(:second_task) { order.job_tasks.create!(title: "Task #2", job_type: print_type) }

  before do
    seed_job_statuses!
    seed_job_order_message!
    create(:job_service, job_service_group: pla, name: "PLA white")
    ActionMailer::Base.deliveries.clear
  end

  def submit_custom(task, name, group = other)
    patch job_order_job_task_path(order, task),
          params: { step: "2", "job_service_name_#{group.id}" => name, job_task: { job_service_id: "custom" } }
  end

  def custom_services = JobService.where(user_created: true)

  def page_text = Capybara.string(response.body).text.squish

  def send_to_staff!
    order.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: owner)
  end

  def quote!(tasks)
    prices = tasks.each_with_object({}) do |task, hash|
      hash["job_task_quote_price_#{task.id}"] = "10"
      hash["task_#{task.id}_service_qty"] = "2"
      hash["task_#{task.id}_service_price"] = "3"
    end
    perform_enqueued_jobs { patch_quote order, prices.merge(approved: "true") }
  end

  def quote_mail_text
    mail = ActionMailer::Base.deliveries.last
    Capybara.string((mail.html_part || mail).decoded).text.squish
  end

  context "on an order without legacy service rows" do
    before { session_login!(owner) }

    it "keeps a separate service per task when two tasks of the order use the same group with different names" do
      submit_custom(first_task, "Wood fill")
      submit_custom(second_task, "Glow in the dark")

      expect(first_task.reload.job_service.name).to eq("Wood fill")
      expect(second_task.reload.job_service.name).to eq("Glow in the dark")
      expect(first_task.job_service).not_to eq(second_task.job_service)
      expect(custom_services.pluck(:name, :job_service_group_id))
        .to contain_exactly(["Wood fill", other.id], ["Glow in the dark", other.id])
      # each new service records its order in job_order_id; the legacy join table is not written
      expect(custom_services.pluck(:job_order_id)).to all(eq(order.id))
      expect(order.reload.job_services).to be_empty
    end

    it "renames the task's own service in place on a resubmit and leaves no service on no task" do
      submit_custom(first_task, "Wood fill")
      service = first_task.reload.job_service

      expect do
        submit_custom(first_task, "Wood fill, darker")
        submit_custom(first_task, "Wood fill, darker")
      end.not_to change(JobService, :count)

      expect(first_task.reload.job_service).to eq(service)
      expect(service.reload).to have_attributes(name: "Wood fill, darker", job_order_id: order.id)
      on_no_task = custom_services.where.not(id: JobTask.where.not(job_service_id: nil).select(:job_service_id))
      expect(on_no_task).to be_empty
    end

    it "gives the task a new service when another task uses its current one" do
      submit_custom(first_task, "Wood fill")
      shared = first_task.reload.job_service
      second_task.update_columns(job_service_id: shared.id) # older code could leave two tasks on one service

      expect { submit_custom(second_task, "Glow in the dark") }.to change(JobService, :count).by(1)

      expect(shared.reload.name).to eq("Wood fill")
      expect(first_task.reload.job_service).to eq(shared)
      expect(second_task.reload.job_service)
        .to have_attributes(name: "Glow in the dark", user_created: true, job_order_id: order.id)
      expect(second_task.job_service).not_to eq(shared)
    end

    it "does not rename a listed service the task is on" do
      listed = JobService.find_by!(name: "PLA white")
      first_task.update!(job_service: listed)

      expect { submit_custom(first_task, "Silk gold", pla) }.to change(JobService, :count).by(1)

      expect(listed.reload.name).to eq("PLA white")
      expect(first_task.reload.job_service).to have_attributes(name: "Silk gold", user_created: true)
    end

    it "makes a separate service for a custom name in another group of the same task" do
      submit_custom(first_task, "Wood fill")
      submit_custom(first_task, "Silk gold", pla)

      expect(first_task.reload.job_service).to have_attributes(name: "Silk gold", job_service_group_id: pla.id)
      expect(custom_services.count).to eq(2)
    end

    it "shows each task's own name to the customer, to staff, in the quote mail and on the invoice" do
      submit_custom(first_task, "Wood fill")
      submit_custom(second_task, "Glow in the dark")

      get job_order_path(order)
      expect(page_text).to include("Wood fill (Other)", "Glow in the dark (Other)")

      send_to_staff!
      session_login!(staff)
      get job_order_path(order)
      modal = Capybara.string(response.body).find("#quote-modal-rendered").text.squish
      expect(modal).to include("Task #1 3D Print - Wood fill (Other)", "Task #2 3D Print - Glow in the dark (Other)")

      quote!([first_task, second_task])
      expect(quote_mail_text).to include("Task #1 (Wood fill - Other )", "Task #2 (Glow in the dark - Other )")

      session_login!(owner)
      get job_order_invoice_path(order)
      expect(page_text).to include("Task #1 - Wood fill (Other)", "Task #2 - Glow in the dark (Other)")
    end
  end

  context "on a legacy order whose join table lists a user-created service in the group" do
    let!(:legacy_service) do
      create(:job_service, job_service_group: other, name: "Carbon fibre", user_created: true).tap do |service|
        order.job_services << service
        first_task.update_columns(job_service_id: service.id) # legacy rows predate the task validation
      end
    end

    before { session_login!(owner) }

    it "gives the second task a new service and leaves the first task's service and name alone" do
      expect { submit_custom(second_task, "Glow in the dark") }.to change(JobService, :count).by(1)

      expect(legacy_service.reload.name).to eq("Carbon fibre")
      expect(first_task.reload.job_service).to eq(legacy_service)
      expect(second_task.reload.job_service)
        .to have_attributes(name: "Glow in the dark", user_created: true, job_order_id: order.id)
      expect(order.reload.job_services).to contain_exactly(legacy_service)
    end

    it "renames the first task's own service in place when only that task uses it" do
      expect { submit_custom(first_task, "Carbon fibre, matte") }.not_to change(JobService, :count)

      expect(first_task.reload.job_service).to eq(legacy_service)
      expect(legacy_service.reload.name).to eq("Carbon fibre, matte")
    end

    it "shows each task's own name to the customer, to staff, in the quote mail and on the invoice" do
      submit_custom(second_task, "Glow in the dark")

      get job_order_path(order)
      expect(page_text).to include("Carbon fibre (Other)", "Glow in the dark (Other)")

      send_to_staff!
      session_login!(staff)
      get job_order_path(order)
      modal = Capybara.string(response.body).find("#quote-modal-rendered").text.squish
      expect(modal).to include("Task #1 3D Print - Carbon fibre (Other)", "Task #2 3D Print - Glow in the dark (Other)")

      quote!([first_task, second_task])
      expect(quote_mail_text).to include("Task #1 (Carbon fibre - Other )", "Task #2 (Glow in the dark - Other )")

      session_login!(owner)
      get job_order_invoice_path(order)
      expect(page_text).to include("Task #1 - Carbon fibre (Other)", "Task #2 - Glow in the dark (Other)")
    end

    it "makes a new service for a custom name in a group the join table does not list" do
      expect { submit_custom(second_task, "Silk gold", pla) }.to change(JobService, :count).by(1)

      expect(legacy_service.reload.name).to eq("Carbon fibre")
      expect(second_task.reload.job_service).to have_attributes(name: "Silk gold", job_service_group_id: pla.id)
    end
  end

  context "with a group id that is not a group of the task's job type",
    mutant_expression: "JobTasksController#update" do
    let(:laser_group) { create(:job_service_group, job_type: JobType.find_or_create_by!(name: "Laser Cut") { |t| t.description = "Laser cutting" }, text_field: :true) }

    before { session_login!(owner) }

    def submit_custom_in(task, name, group_id, locale: "en")
      patch job_order_job_task_path(order, task, locale: locale),
            params: { step: "2", "job_service_name_#{group_id}" => name, job_task: { job_service_id: "custom" } }
    end

    it "refuses a group of another job type and keeps the task's service" do
      submit_custom(first_task, "Wood fill")
      service = first_task.reload.job_service

      expect { submit_custom_in(first_task, "Engraved oak", laser_group.id) }.not_to change(JobService, :count)
      expect(flash[:alert]).to include("Job service is not available for this task")
      expect(first_task.reload.job_service).to eq(service)
      expect(service.reload.name).to eq("Wood fill")
    end

    it "refuses a group id that does not exist, in English and French" do
      missing_id = reserve_id(JobServiceGroup)

      expect { submit_custom_in(first_task, "Wood fill", missing_id) }.not_to change(JobService, :count)
      expect(response).to have_http_status(:redirect)
      expect(flash[:alert]).to include("Job service is not available for this task")

      submit_custom_in(first_task, "Wood fill", missing_id, locale: "fr")
      expect(flash[:alert]).to include("n'est pas disponible pour cette tâche")
      expect(first_task.reload.job_service).to be_nil
    end
  end
end
