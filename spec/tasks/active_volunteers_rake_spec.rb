# frozen_string_literal: true

require "rails_helper"
require "rake"

# The same user and task can have several ended joins (left, then removed, then completed...). The task is counted
# once per join, which changes nothing: the volunteer is active when any of their tasks is completed.
RSpec.describe "active_volunteers:check_volunteers_tasks_performance",
  mutant_expression: ["Program.refresh_volunteer_task_activity!", "Program.set_volunteer_activity!"] do
  let(:user) { create(:user, :volunteer_with_volunteer_program) }

  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("active_volunteers:check_volunteers_tasks_performance")
    Rake::Task["active_volunteers:check_volunteers_tasks_performance"].reenable
  end

  def program_active = user.programs.find_by(program_type: Program::VOLUNTEER).active

  it "treats a volunteer with two ended joins on a completed task as active" do
    task = create(:volunteer_task, status: "completed")
    create(:volunteer_task_join, :left, volunteer_task: task, user: user)
    create(:volunteer_task_join, :completed, volunteer_task: task, user: user)
    user.programs.find_by(program_type: Program::VOLUNTEER).update!(active: false)

    Rake::Task["active_volunteers:check_volunteers_tasks_performance"].invoke

    expect(program_active).to be(true)
  end

  it "treats a volunteer with two ended joins on an open task as inactive" do
    task = create(:volunteer_task, status: "open")
    create(:volunteer_task_join, :left, volunteer_task: task, user: user)
    create(:volunteer_task_join, :not_active, volunteer_task: task, user: user)

    Rake::Task["active_volunteers:check_volunteers_tasks_performance"].invoke

    expect(program_active).to be(false)
  end

  it "marks a volunteer with no tasks inactive and leaves a volunteer with a completed task active" do
    user.programs.find_by(program_type: Program::VOLUNTEER).update!(active: true)
    other = create(:user, :volunteer_with_volunteer_program)
    task = create(:volunteer_task, status: "completed")
    create(:volunteer_task_join, :completed, volunteer_task: task, user: other)

    Rake::Task["active_volunteers:check_volunteers_tasks_performance"].invoke

    expect(program_active).to be(false)
    expect(other.programs.find_by(program_type: Program::VOLUNTEER).active).to be(true)
  end

  # The database refuses to set a volunteer program inactive (a check constraint, undone with the test transaction):
  # the first volunteer's change must not be kept when a later one cannot be made.
  it "changes no volunteer when one of the changes is refused" do
    task = create(:volunteer_task, status: "completed")
    create(:volunteer_task_join, :completed, volunteer_task: task, user: user)
    user.programs.find_by(program_type: Program::VOLUNTEER).update!(active: false)
    idle = create(:user, :volunteer_with_volunteer_program)
    idle.programs.find_by(program_type: Program::VOLUNTEER).update!(active: true)
    ActiveRecord::Base.connection.execute(
      "ALTER TABLE programs ADD CONSTRAINT refuse_inactive_in_spec CHECK (active IS NOT FALSE) NOT VALID"
    )

    expect { Rake::Task["active_volunteers:check_volunteers_tasks_performance"].invoke }
      .to raise_error(ActiveRecord::StatementInvalid)

    expect(program_active).to be(false)
    expect(idle.programs.find_by(program_type: Program::VOLUNTEER).active).to be(true)
  end

  # A join with no user must not stop the run from deactivating volunteers (NOT IN over a NULL matches nothing).
  it "still marks a volunteer with no completed task inactive when a completed join has no user" do
    user.programs.find_by(program_type: Program::VOLUNTEER).update!(active: true)
    task = create(:volunteer_task, status: "completed")
    create(:volunteer_task_join, :completed, volunteer_task: task, user: nil)

    Rake::Task["active_volunteers:check_volunteers_tasks_performance"].invoke

    expect(program_active).to be(false)
  end
end
