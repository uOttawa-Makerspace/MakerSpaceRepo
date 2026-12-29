# frozen_string_literal: true

require "rails_helper"

# The websocket follows an admin's role preview like the pages do: previewing as a regular user, the
# connection's user is not staff, so staff-only channels refuse the subscription.
RSpec.describe "Role preview on the websocket" do
  let(:admin) { create(:user, :admin) }
  let(:space) { create(:space) }

  describe ApplicationCable::Connection, type: :channel do
    it "identifies the admin with the session's previewed role applied" do
      connect "/cable", session: { user_id: admin.id, previewed_role: "regular_user" }

      expect(connection.current_user).to eq(admin)
      expect(connection.current_user).to have_attributes(staff?: false, previewed_role: "regular_user")
    end

    it "identifies the admin as an admin without a preview" do
      connect "/cable", session: { user_id: admin.id }

      expect(connection.current_user.admin?).to be(true)
    end
  end

  describe StaffDashboardChannel, type: :channel do
    it "refuses an admin previewing as a regular user" do
      stub_connection current_user: admin.preview_as("regular_user")
      subscribe(space_id: space.id)

      expect(subscription).to be_rejected
    end

    it "admits an admin previewing as staff" do
      stub_connection current_user: admin.preview_as("staff")
      subscribe(space_id: space.id)

      expect(subscription).to be_confirmed
    end
  end
end
