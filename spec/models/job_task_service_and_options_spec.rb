# frozen_string_literal: true

require "rails_helper"

# Which job service a task may be given, and which other task of the order already has an option.
RSpec.describe JobTask, "services and options", type: :model,
  mutant_expression: ["JobTask#job_service_belongs_to_task", "JobTask#other_task_ids_using"] do
  let(:job_type) { create(:job_type) }
  let(:group) { create(:job_service_group, job_type: job_type) }
  let(:order) { create(:job_order) }
  let(:task) { order.job_tasks.create!(title: "Task", job_type: job_type) }
  let(:listed) { create(:job_service, job_service_group: group, user_created: false) }
  let(:custom) { create(:job_service, job_service_group: group, user_created: true) }

  def refused?(subject_task, service)
    subject_task.job_service = service
    subject_task.valid?
    subject_task.errors.added?(:job_service, :not_available_for_task)
  end

  describe "a listed service" do
    it "is allowed from a group of the task's job type only" do
      elsewhere = create(:job_service, user_created: false)

      expect(refused?(task, listed)).to be(false)
      expect(task).to be_valid
      expect(refused?(task, elsewhere)).to be(true)
    end

    it "is refused for a task without a job type" do
      untyped = order.job_tasks.create!(title: "Untyped")

      expect(refused?(untyped, listed)).to be(true)
    end

    it "may be taken off a task" do
      task.update!(job_service: listed)

      expect(refused?(task, nil)).to be(false)
      expect(task).to be_valid
    end
  end

  describe "a custom service" do
    it "is allowed when it was just made for this task" do
      task.new_custom_service = custom

      expect(refused?(task, custom)).to be(false)
    end

    it "is allowed when a task of this order already has it" do
      order.job_tasks.create!(title: "First", job_type: job_type).update_columns(job_service_id: custom.id)

      expect(refused?(task, custom)).to be(false)
    end

    it "is refused when it belongs to another order's task or to none, whatever was made for this task" do
      create(:job_order).job_tasks.create!(title: "Theirs").update_columns(job_service_id: custom.id)
      on_no_task, just_made = create_list(:job_service, 2, job_service_group: group, user_created: true)
      task.new_custom_service = just_made

      expect(refused?(task, custom)).to be(true)
      expect(refused?(task, on_no_task)).to be(true)
    end
  end

  describe "#other_task_ids_using" do
    it "gives the lowest other task of this order for each asked option, leaving out unused ones" do
      shared, mine_only, unasked, unused = create_list(:job_option, 4)
      choose = ->(owner_task, *options) { options.each { |o| owner_task.job_task_options.create!(job_option: o) } }
      choose.call(task, shared, mine_only)
      second = order.job_tasks.create!(title: "Second")
      third = order.job_tasks.create!(title: "Third")
      choose.call(third, shared)
      choose.call(second, shared, unasked)
      choose.call(create(:job_order).job_tasks.create!(title: "Theirs"), mine_only, unused)

      expect(task.other_task_ids_using([shared.id, mine_only.id, unused.id])).to eq(shared.id => second.id)
    end
  end
end

RSpec.describe JobTaskOption, "stored file names", type: :model,
  mutant_expression: "JobTaskOption#prefix_file_names" do
  let(:option) { create(:job_task_option) }

  it "prefixes its option file's name with JMTS once, keeping a name that already starts so" do
    option.option_file.attach(FilesTestHelper.png)

    2.times { JobTaskOption.find(option.id).prefix_file_names }
    expect(option.reload.option_file.filename.to_s).to eq("JMTS_#{FilesTestHelper.png_name}")

    option.option_file.blob.update!(filename: "JMTS-older.png")
    JobTaskOption.find(option.id).prefix_file_names
    expect(option.reload.option_file.filename.to_s).to eq("JMTS-older.png")
  end
end
