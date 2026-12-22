# frozen_string_literal: true

require "rails_helper"

# What the customer's wizard saves: the options its options step offers, and the files its own steps have fields for.
RSpec.describe "Job order wizard saved input", type: :request, mutant_expression: "JobTasksController*" do
  let(:owner) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }
  let(:order) { make_job_order!(owner: owner) }
  let(:print_type) { JobType.find_by!(name: "3D Print") }
  let(:laser_type) { JobType.find_by!(name: "Laser Cut") }
  let(:task) { order.job_tasks.create!(title: "Task #1", job_type: print_type) }
  let(:other_task) { order.job_tasks.create!(title: "Task #2", job_type: print_type) }
  let(:kept) { add_option("Kept option") }

  before do
    seed_job_statuses!
    seed_job_types!
    task
    kept
    session_login!(owner)
  end

  def add_option(name, type: print_type, **attributes)
    create(:job_option, name: name, is_deleted: false, **attributes).tap { |option| type.job_options << option }
  end

  def save_options(*ids, locale: nil, **extra)
    patch job_order_job_task_path(order, task, locale: locale),
          params: { step: "3", job_task: { job_task_options_attributes: ids.map { |id| { job_option_id: id } } } }
            .merge(extra)
  end

  def saved_option_ids
    task.reload.job_task_options.map(&:job_option_id)
  end

  def listed_option_ids
    get edit_job_order_job_task_path(order, task, step: 3)
    Nokogiri::HTML(response.body).css("input.option-checkbox").map { |box| box["data-option-id"].to_i }
  end

  def expect_refused(message, step: 3)
    expect(response).to redirect_to(edit_job_order_job_task_path(order, task, step: step))
    expect(flash[:alert]).to eq(message)
  end

  it "ignores a task field that has no column and saves the rest of the step" do
    patch job_order_job_task_path(order, task),
          params: { step: "2", job_task: { comments: "blue please", user_files: [FilesTestHelper.png] } }

    expect(response).to redirect_to(edit_job_order_job_task_path(order, task, step: 3))
    expect(task.reload.user_files.count).to eq(1)
  end

  describe "staff files" do
    before { task.staff_files.attach(FilesTestHelper.pdf) }

    def staff_file_names
      task.reload.staff_files.map { |file| file.filename.to_s }
    end

    it "stay as they are while the rest of the customer's step is saved" do
      before_ids = task.staff_files.map(&:blob_id)

      patch job_order_job_task_path(order, task), params: { step: "2", comments: "blue please", job_task: {
        staff_files: [FilesTestHelper.stl], user_files: [FilesTestHelper.png]
      } }

      expect(task.reload.staff_files.map(&:blob_id)).to eq(before_ids)
      expect(order.chat_messages.pluck(:message)).to eq(["blue please"])
      expect(task.user_files.count).to eq(1)
    end

    it "are still attached through the staff quote form" do
      order.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: owner)
      session_login!(staff)

      patch_quote(order, { approved: "true", "job_task_quote_price_#{task.id}" => "10",
                           "task_#{task.id}_staff_files" => [FilesTestHelper.stl] })

      expect(staff_file_names).to include("#{order.id}_#{FilesTestHelper.stl_name}")
    end
  end

  describe "options" do
    let(:wrong_type) { add_option("Laser only", type: laser_type) }
    let(:retired) { add_option("Retired").tap { |o| o.update_column(:is_deleted, true) } }
    let(:shared) { add_option("Shared", is_job_wide: true) }
    let(:unavailable) { "An option you selected is not available for this task" }

    it "refuses an option of another job type and saves nothing of the step" do
      task.job_task_options.create!(job_option: kept)

      save_options(wrong_type.id, comments: "please")

      expect_refused(unavailable)
      expect(saved_option_ids).to eq([kept.id])
      expect(order.chat_messages).to be_empty
    end

    it "refuses a deleted option the task does not have, saving none of the options sent with it" do
      save_options(kept.id, retired.id)

      expect_refused(unavailable)
      expect(saved_option_ids).to be_empty
    end

    it "refuses a job-wide option another task has" do
      other_task.job_task_options.create!(job_option: shared)

      save_options(shared.id)

      expect_refused("An option you selected is already on another task of this order")
      expect(saved_option_ids).to be_empty
    end

    it "refuses the same option to an admin editing the owner's order" do
      session_login!(create(:user, :admin))

      save_options(wrong_type.id)

      expect_refused(unavailable)
      expect(saved_option_ids).to be_empty
    end

    it "checks an option against the job type the same step gives the task, and leaves both as they were" do
      task.job_task_options.create!(job_option: kept)
      print_only = add_option("Print only")

      patch job_order_job_task_path(order, task), params: { step: "3", job_task: {
        job_type_id: laser_type.id, job_task_options_attributes: [{ job_option_id: print_only.id }]
      } }

      expect_refused(unavailable)
      expect(task.reload.job_type).to eq(print_type)
      expect(saved_option_ids).to eq([kept.id])
    end

    it "saves an option of the job type the same step gives the task" do
      laser_only = wrong_type

      patch job_order_job_task_path(order, task), params: { step: "3", job_task: {
        job_type_id: laser_type.id, job_task_options_attributes: [{ job_option_id: laser_only.id }]
      } }

      expect(task.reload.job_type).to eq(laser_type)
      expect(saved_option_ids).to eq([laser_only.id])
    end

    it "gives the reason in French" do
      save_options(wrong_type.id, locale: :fr)

      expect(flash[:alert]).to eq("Une option sélectionnée n'est pas disponible pour cette tâche")
    end

    it "gives the reason in French for a job-wide option another task has" do
      other_task.job_task_options.create!(job_option: shared)

      save_options(shared.id, locale: :fr)

      expect(flash[:alert]).to eq("Une option sélectionnée est déjà sur une autre tâche de cette commande")
    end

    it "still refuses an option that does not exist" do
      save_options(0)

      expect_refused("Job option must exist")
      expect(saved_option_ids).to be_empty
    end

    it "keeps a deleted option already on the task, with its file, when the step is sent again" do
      row = task.job_task_options.create!(job_option: kept)
      row.option_file.attach(FilesTestHelper.stl)
      blob_id = row.option_file.blob_id
      kept.update_column(:is_deleted, true)

      save_options(kept.id)

      expect(flash[:alert]).to be_nil
      expect(task.reload.job_task_options.map { |o| [o.id, o.option_file.blob_id] }).to eq([[row.id, blob_id]])
    end

    it "keeps a job-wide option already on the task when the step is sent again" do
      row = task.job_task_options.create!(job_option: shared)

      save_options(shared.id)

      expect(flash[:alert]).to be_nil
      expect(task.reload.job_task_options.map(&:id)).to eq([row.id])
    end

    it "refuses an option an admin edited after the page was loaded, then lists the new one" do
      expect(listed_option_ids).to eq([kept.id])
      session_login!(create(:user, :admin))
      patch admin_job_option_path(kept),
            params: { job_option: { name: "Kept option", fee: 9, job_type_ids: [print_type.id] } }
      replacement = JobOption.find_by!(name: "Kept option")
      session_login!(owner)

      save_options(kept.id)

      expect_refused(unavailable)
      expect(saved_option_ids).to be_empty
      expect(listed_option_ids).to eq([replacement.id])
    end

    it "does not send a quoted order back to staff when the step is refused" do
      order.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: owner)
      order.job_order_statuses.create!(job_status: JobStatus.user_approval, user: staff)

      expect { save_options(wrong_type.id) }.not_to(change { order.job_order_statuses.count })

      expect_refused(unavailable)
      expect(saved_option_ids).to be_empty
    end
  end

  describe "services" do
    let(:group) { create(:job_service_group, job_type: print_type, name: "PLA", text_field: :option) }
    let(:service) { create(:job_service, job_service_group: group, name: "PLA white") }

    def choose_service(id, **extra)
      patch job_order_job_task_path(order, task),
            params: { step: "2", job_task: { job_service_id: id }.merge(extra) }
    end

    def expect_service_refused
      expect_refused("Job service is not available for this task", step: 2)
      expect(task.reload.job_service_id).to be_nil
    end

    it "refuses the row an admin's edit left behind" do
      old_id = service.id
      session_login!(create(:user, :admin))
      patch admin_job_service_path(service), params: { job_service: { name: "PLA white", internal_price: 20 } }
      session_login!(owner)

      choose_service(old_id)

      expect_service_refused
    end

    it "refuses a service in a deleted group" do
      service
      group.update_column(:is_deleted, true)

      choose_service(service.id)

      expect_service_refused
    end

    it "refuses a new custom service in a deleted group, and keeps none" do
      group.update_column(:is_deleted, true)

      expect do
        patch job_order_job_task_path(order, task), params: {
          step: "2", "job_service_name_#{group.id}" => "Glow", job_task: { job_service_id: "custom" }
        }
      end.not_to change(JobService, :count)

      expect_service_refused
    end

    it "still saves a new custom service in a listed group" do
      patch job_order_job_task_path(order, task), params: {
        step: "2", "job_service_name_#{group.id}" => "Glow", job_task: { job_service_id: "custom" }
      }

      expect(task.reload.job_service).to have_attributes(name: "Glow", user_created: true, is_deleted: false)
    end

    it "keeps a since-deleted service the task already has while the rest of the step is saved" do
      task.update!(job_service: service)
      service.update_column(:is_deleted, true)

      choose_service(service.id, user_files: [FilesTestHelper.png])

      expect(flash[:alert]).to be_nil
      expect(task.reload.job_service_id).to eq(service.id)
      expect(task.user_files.count).to eq(1)
    end
  end
end
