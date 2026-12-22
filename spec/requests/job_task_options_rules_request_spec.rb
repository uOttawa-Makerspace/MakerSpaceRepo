# frozen_string_literal: true

require "rails_helper"

# What the customer's wizard saves of the files sent with its steps.
RSpec.describe "Job order wizard saved input", type: :request, mutant_expression: "JobTasksController*" do
  let(:owner) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }
  let(:order) { make_job_order!(owner: owner) }
  let(:print_type) { JobType.find_by!(name: "3D Print") }
  let(:task) { order.job_tasks.create!(title: "Task #1", job_type: print_type) }

  before do
    seed_job_statuses!
    seed_job_types!
    task
    session_login!(owner)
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
end
