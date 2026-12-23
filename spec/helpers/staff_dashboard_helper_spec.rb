# frozen_string_literal: true

require "rails_helper"

RSpec.describe StaffDashboardHelper, type: :helper do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, :regular_user) }
  let(:makerspace) { create(:space, name: "Here Lab") }
  let(:elsewhere) { create(:space, name: "Elsewhere Lab") }

  before { travel_to Time.zone.local(2026, 2, 10, 15, 0, 0) }

  def visit_of(space, ended:)
    create(:lab_session, user: user, space: space, sign_in_time: ended - 1.hour, sign_out_time: ended)
  end

  describe "#return_no_waiver_id" do
    it "marks the row of a user who has not accepted the waiver" do
      expect(helper.return_no_waiver_id(build(:user, read_and_accepted_waiver_form: false))).to eq("no-waiver")
      expect(helper.return_no_waiver_id(build(:user, read_and_accepted_waiver_form: true))).to eq("")
    end
  end

  describe "#last_seen_text" do
    it "says when the newest visit ended and in which space" do
      visit_of(elsewhere, ended: 3.days.ago)
      visit_of(makerspace, ended: 2.hours.ago)

      expect(helper.last_seen_text(user)).to eq("about 2 hours ago at Here Lab")
    end

    it "is blank for a user who never signed in" do
      expect(helper.last_seen_text(user)).to be_nil
    end
  end

  describe "#previous_visit_text" do
    it "says when the visit before the newest one ended and in which space" do
      visit_of(makerspace, ended: 5.days.ago)
      visit_of(elsewhere, ended: 3.days.ago)
      visit_of(makerspace, ended: 2.hours.ago)

      expect(helper.previous_visit_text(user)).to eq("3 days ago at Elsewhere Lab")
    end

    it "is blank on a first visit" do
      visit_of(makerspace, ended: 2.hours.ago)

      expect(helper.previous_visit_text(user)).to be_nil
    end
  end
end
