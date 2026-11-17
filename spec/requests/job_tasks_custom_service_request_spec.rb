# frozen_string_literal: true

require "rails_helper"

# The wizard's custom service ("Enter custom settings" in a group that offers a text field). The controller looks up
# one user-created service per (order, group) through the order's job_services list, renames it to the typed name
# and puts it on the task. That list is the legacy job_orders_services join table, which the wizard never writes:
# - on an order without join rows (every order made since tasks replaced order-level services), each submit makes a
#   new user-created service; a task keeps its own name, and a resubmit leaves the previous service on no task;
# - on a legacy order whose join table lists a user-created service in that group, the submit renames that service
#   and puts it on the task, so every task of the order that shows it shows the new name.
# The groups mirror the production 3D Print groups: PLA (listed services plus a custom option) and Other (custom only).
RSpec.describe "Job task custom service", type: :request do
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
    patch_quote order, prices.merge(approved: "true")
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
      # the service is not linked to the order: neither the join table nor the job_order_id column is written
      expect(order.reload.job_services).to be_empty
      expect(custom_services.pluck(:job_order_id)).to all(be_nil)
    end

    it "makes a new service on every resubmit and leaves the previous one on no task" do
      submit_custom(first_task, "Wood fill")
      submit_custom(first_task, "Wood fill, darker")
      submit_custom(first_task, "Wood fill, darker")

      expect(custom_services.count).to eq(3)
      expect(first_task.reload.job_service.name).to eq("Wood fill, darker")
      on_no_task = custom_services.where.not(id: JobTask.where.not(job_service_id: nil).select(:job_service_id))
      expect(on_no_task.pluck(:name)).to contain_exactly("Wood fill", "Wood fill, darker")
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

    it "renames the first task's service and puts it on the second task when the second task gets a custom name" do
      expect { submit_custom(second_task, "Glow in the dark") }.not_to change(JobService, :count)

      expect(legacy_service.reload.name).to eq("Glow in the dark")
      expect(second_task.reload.job_service).to eq(legacy_service)
      expect(first_task.reload.job_service.name).to eq("Glow in the dark")
    end

    it "shows the new name on both tasks to the customer, to staff, in the quote mail and on the invoice" do
      submit_custom(second_task, "Glow in the dark")

      get job_order_path(order)
      expect(page_text).not_to include("Carbon fibre")
      expect(page_text.scan("Glow in the dark (Other)").size).to eq(2)

      send_to_staff!
      session_login!(staff)
      get job_order_path(order)
      modal = Capybara.string(response.body).find("#quote-modal-rendered").text.squish
      expect(modal).to include("Task #1 3D Print - Glow in the dark (Other)", "Task #2 3D Print - Glow in the dark (Other)")

      quote!([first_task, second_task])
      expect(quote_mail_text).to include("Task #1 (Glow in the dark - Other )", "Task #2 (Glow in the dark - Other )")

      session_login!(owner)
      get job_order_invoice_path(order)
      expect(page_text).to include("Task #1 - Glow in the dark (Other)", "Task #2 - Glow in the dark (Other)")
    end

    it "makes a new service for a custom name in a group the join table does not list" do
      expect { submit_custom(second_task, "Silk gold", pla) }.to change(JobService, :count).by(1)

      expect(legacy_service.reload.name).to eq("Carbon fibre")
      expect(second_task.reload.job_service).to have_attributes(name: "Silk gold", job_service_group_id: pla.id)
    end
  end
end
