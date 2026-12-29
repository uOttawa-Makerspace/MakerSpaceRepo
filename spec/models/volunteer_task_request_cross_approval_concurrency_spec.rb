# frozen_string_literal: true

require "rails_helper"

# Paying locks the volunteer's row: two payments to one volunteer take turns, and neither waits for a row that only
# refers to the volunteer.
#
# That is what lets two staff members approve each other's task requests at the same moment. Completing the join
# records who ended it, whose foreign key holds the approver's own row; paying then locks the volunteer's row. A
# lock that waits for the foreign key's leaves both waiting and the database ends one.
RSpec.describe VolunteerTaskRequest, "#pay_award and the volunteer's row", type: :model do
  self.use_transactional_tests = false

  let(:rows) { [VolunteerHour, CcMoney, VolunteerTaskRequest, VolunteerTaskJoin, VolunteerTask, Space, Program, User] }

  before { mark_ids(*rows) }
  let!(:first_staff) { create(:user, :staff) }
  let!(:second_staff) { create(:user, :staff) }
  let!(:task) { create(:volunteer_task, cc: 12, hours: 3.5) }
  let!(:requests) do
    [first_staff, second_staff].map do |user|
      create(:volunteer_task_join, user: user, volunteer_task: task)
      create(:volunteer_task_request, :not_processed, user: user, volunteer_task: task)
    end
  end

  after { delete_created_since_mark(*rows) }

  # What VolunteerTaskRequestsController#apply_approval does, stopped between the join and the payment until both
  # sides have completed theirs.
  def approve(request, approver:, joined:, resume:)
    request.with_lock do
      request.update!(approval: true)
      request.volunteer_task_join.finish!(:completed, by: approver)
      joined << true
      ThreadPause.park(resume)
      request.pay_award
    end
  end

  it "waits for another payment holding the volunteer's row" do
    other = -> { User.lock(User::GUARD_LOCK_MODE).find(first_staff.id) }

    while_another_writes(other) { VolunteerTaskRequest.find(requests.first.id).pay_award }

    expect(CcMoney.where(volunteer_task_id: task.id).pluck(:user_id)).to eq([first_staff.id])
  end

  it "does not wait for a row that only refers to the volunteer" do
    while_another_refers_to(first_staff) { VolunteerTaskRequest.find(requests.first.id).pay_award }

    expect(VolunteerHour.where(volunteer_task_id: task.id).pluck(:user_id)).to eq([first_staff.id])
  end

  it "pays both of two staff members who approve each other" do
    joined = Queue.new
    resume = Queue.new
    sides = requests.zip([second_staff, first_staff]).map do |request, approver|
      in_thread { approve(VolunteerTaskRequest.find(request.id), approver: approver, joined: joined, resume: resume) }
    end
    ThreadPause.await_all(joined, 2)
    resume.close

    expect(sides.map(&:value).grep(StandardError)).to be_empty
    paid = CcMoney.where(volunteer_task_id: task.id).pluck(:user_id)
    expect(paid).to contain_exactly(first_staff.id, second_staff.id)
    expect(VolunteerHour.where(volunteer_task_id: task.id).count).to eq(2)
  end
end
