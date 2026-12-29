# frozen_string_literal: true

require "rails_helper"

# Two admins save the same event at the same moment, each from their own database session.
RSpec.describe Event, "staff saved twice at once", type: :model do
  self.use_transactional_tests = false

  let!(:staff) { create(:user, :staff) }
  let!(:event) { create(:event) }

  after do
    EventAssignment.where(event_id: event.id).delete_all
    Event.where(id: event.id).delete_all
    Space.where(id: event.space_id).delete_all
    User.unscoped.where(id: [staff.id, event.created_by_id]).delete_all
  end

  def save_from_another_dialog
    Event.find(event.id).update_with_staff!({}, Event::StaffChoice.new(chosen: [staff.id], shown: []))
  end

  it "gives the person one row" do
    while_another_writes(-> { save_from_another_dialog }) { save_from_another_dialog }

    expect(EventAssignment.where(event_id: event.id).pluck(:user_id)).to eq([staff.id])
  end
end
