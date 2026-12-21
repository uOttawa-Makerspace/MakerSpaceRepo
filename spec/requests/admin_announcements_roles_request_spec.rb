# frozen_string_literal: true

require "rails_helper"

# Admin::AnnouncementsController writes: admin only. Staff manage the staff-side /announcements pages, not these.
RSpec.describe "Admin announcement writes by role", type: :request,
                                                    mutant_expression: "Admin::AnnouncementsController*" do
  include SpacesSpecHelpers

  let!(:announcement) { create(:announcement, description: "Original") }

  let(:calls) do
    {
      create: -> { post admin_announcements_path, params: { announcement: { description: "Nope" } } },
      update: -> { patch admin_announcement_path(announcement), params: { announcement: { description: "Nope" } } },
      destroy: -> { delete admin_announcement_path(announcement) }
    }
  end

  %i[guest regular staff].each do |role|
    it "bounces #{role} without changes" do
      expect_bounced(role, calls, state: -> { Announcement.order(:id).map(&:attributes) })
    end
  end
end
