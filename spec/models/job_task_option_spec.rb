# frozen_string_literal: true

require "rails_helper"

RSpec.describe JobTaskOption, type: :model do
  let(:print_type) { JobType.create!(name: "3D Print") }
  let(:order) { create(:job_order) }
  let(:task) { order.job_tasks.create!(title: "Task #1", job_type: print_type) }
  let(:other_task) { order.job_tasks.create!(title: "Task #2", job_type: print_type) }

  def add_option(type: print_type, **attributes)
    create(:job_option, is_deleted: false, **attributes).tap { |option| type&.job_options&.<<(option) }
  end

  def errors_for(option, on: task)
    described_class.new(job_task: on, job_option: option).tap { |row| row.valid?(:wizard) }.errors.map(&:type)
  end

  describe "the option the wizard may give a task" do
    it "may be one of the task's job type" do
      expect(errors_for(add_option)).to be_empty
    end

    it "may not be one of another job type, or of none" do
      laser = JobType.create!(name: "Laser Cut")

      expect(errors_for(add_option(type: laser))).to eq([:option_not_available])
      expect(errors_for(add_option(type: nil))).to eq([:option_not_available])
    end

    it "may not be any option on a task without a job type" do
      blank = order.job_tasks.create!(title: "Blank")

      expect(errors_for(add_option, on: blank)).to eq([:option_not_available])
    end

    it "may not be a deleted one" do
      expect(errors_for(add_option.tap { |o| o.update_column(:is_deleted, true) })).to eq([:option_not_available])
    end

    it "may not be a job-wide one another task of the order has" do
      shared = add_option(is_job_wide: true)
      other_task.job_task_options.create!(job_option: shared)

      expect(errors_for(shared)).to eq([:option_on_another_task])
    end

    it "may be one another task has when it is not job-wide" do
      plain = add_option(is_job_wide: false)
      other_task.job_task_options.create!(job_option: plain)

      expect(errors_for(plain)).to be_empty
    end

    it "only has to exist for a row that keeps its option" do
      row = task.job_task_options.create!(job_option: add_option)
      row.job_option.update_column(:is_deleted, true)
      task.update!(job_type: nil)

      expect(described_class.find(row.id)).to be_valid(:wizard)
    end

    it "is checked again when a saved row is given another option" do
      row = task.job_task_options.create!(job_option: add_option)
      row.job_option = add_option(type: nil)

      expect(row).not_to be_valid(:wizard)
    end
  end

  describe "JobTask#available_job_options" do
    it "lists the type's options that are not deleted, plus the deleted ones already on the task" do
      current = add_option
      mine = add_option
      task.job_task_options.create!(job_option: mine)
      gone = add_option
      [mine, gone].each { |o| o.update_column(:is_deleted, true) }
      add_option(type: nil)

      expect(task.available_job_options).to contain_exactly(current, mine)
    end
  end
end
