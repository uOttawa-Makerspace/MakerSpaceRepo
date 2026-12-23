# frozen_string_literal: true

require "rails_helper"

RSpec.describe User, "#visits_in_past_two_months", mutant_expression: "User#visits_in_past_two_months" do
  include ActiveSupport::Testing::TimeHelpers

  around { |example| travel_to(Time.zone.local(2027, 3, 12, 12)) { example.run } }

  let(:space) { create(:space) }
  let(:user) { create(:user, :regular_user) }

  def visit(at, where: space, by: user)
    create(:lab_session, user: by, space: where, created_at: at, sign_in_time: at, sign_out_time: at + 1.hour)
  end

  it "counts the visits from two months ago up to now, both ends included" do
    [Time.current, 1.month.ago, 2.months.ago].each { |at| visit(at) }

    expect(user.visits_in_past_two_months(space)).to eq(3)
  end

  it "leaves out visits before or after the two months" do
    visit(2.months.ago - 1.second)
    visit(1.second.from_now)

    expect(user.visits_in_past_two_months(space)).to eq(0)
  end

  it "leaves out visits to another space, and another user's" do
    visit(1.day.ago, where: create(:space))
    visit(1.day.ago, by: create(:user, :regular_user))

    expect(user.visits_in_past_two_months(space)).to eq(0)
  end

  it "reads the loaded sessions, without a query" do
    visit(1.day.ago)
    listed = User.includes(:lab_sessions).find(user.id)

    expect(count_queries { expect(listed.visits_in_past_two_months(space)).to eq(1) }).to eq(0)
  end
end
