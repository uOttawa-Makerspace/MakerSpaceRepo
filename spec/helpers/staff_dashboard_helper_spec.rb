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

    it "says where somebody is now while the visit goes on, not when its planned end is" do
      visit_of(makerspace, ended: 6.hours.from_now)

      expect(helper.last_seen_text(user)).to eq("now at Here Lab")
      expect(I18n.with_locale(:fr) { helper.last_seen_text(user) }).to eq("maintenant à Here Lab")
    end

    it "counts from a visit that ends at this very moment, which is over" do
      visit_of(makerspace, ended: Time.zone.now)

      expect(helper.last_seen_text(user)).to eq("less than a minute ago at Here Lab")
    end

    it "is blank for a user who never signed in" do
      expect(helper.last_seen_text(user)).to be_nil
    end
  end

  describe "#departure_text" do
    it "counts from the end of the newest visit to the space, and says \"now\" while it goes on" do
      visit_of(makerspace, ended: 2.hours.ago)
      visit_of(elsewhere, ended: 1.hour.from_now)

      expect(helper.departure_text(user, makerspace)).to eq("about 2 hours ago at Here Lab")
      expect(helper.departure_text(user, elsewhere)).to eq("now at Elsewhere Lab")
    end
  end

  describe "#previous_visit_text" do
    it "says when the visit before the newest one ended and in which space" do
      visit_of(makerspace, ended: 5.days.ago)
      visit_of(elsewhere, ended: 3.days.ago)
      visit_of(makerspace, ended: 2.hours.ago)

      expect(helper.previous_visit_text(user)).to eq("3 days ago at Elsewhere Lab")
    end

    it "says \"now\" when the visit before the newest one still goes on" do
      visit_of(elsewhere, ended: 2.hours.from_now)
      visit_of(makerspace, ended: 3.hours.from_now)

      expect(helper.previous_visit_text(user)).to eq("now at Elsewhere Lab")
    end

    it "is blank on a first visit" do
      visit_of(makerspace, ended: 2.hours.ago)

      expect(helper.previous_visit_text(user)).to be_nil
    end
  end
end
