# frozen_string_literal: true

require "rails_helper"

# The user's active membership is the paid one that ends last, whether the memberships are asked of
# the database or were loaded before (the staff dashboard loads them for all its rows).
RSpec.describe User, "#active_membership", mutant_expression: "User#active_membership" do
  include ActiveSupport::Testing::TimeHelpers

  around { |example| travel_to(Time.zone.local(2027, 3, 12, 12)) { example.run } }

  let(:user) { create(:user, :regular_user) }

  def membership(ends, status: "paid")
    create(:membership, user: user, status: status, start_date: ends - 30.days, end_date: ends)
  end

  shared_examples "the choice of the active membership" do
    it "is the paid one that ends last" do
      membership(1.day.from_now)
      last = membership(2.months.from_now)
      membership(1.month.from_now)

      expect(found.active_membership).to eq(last)
      expect(found.has_active_membership?).to be(true)
    end

    it "passes over a paid one without an end date" do
      membership(1.month.from_now).update_columns(end_date: nil)

      expect(found.active_membership).to be_nil
      expect(found.has_active_membership?).to be(false)
    end

    it "is nil when the others are over, ending now, pending or revoked" do
      membership(1.second.ago)
      membership(Time.current)
      membership(1.year.from_now, status: "pending")
      membership(1.year.from_now, status: "revoked")

      expect(found.active_membership).to be_nil
      expect(found.has_active_membership?).to be(false)
    end
  end

  context "when the memberships are not loaded" do
    def found = User.find(user.id)

    it_behaves_like "the choice of the active membership"
  end

  context "when the memberships are loaded" do
    def found = User.includes(:memberships).find(user.id)

    it_behaves_like "the choice of the active membership"

    it "is read without a query" do
      membership(1.month.from_now)
      listed = found

      expect(count_queries { listed.active_membership }).to eq(0)
    end
  end
end
