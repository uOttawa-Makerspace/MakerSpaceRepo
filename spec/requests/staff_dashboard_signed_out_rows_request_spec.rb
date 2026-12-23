# frozen_string_literal: true

require "rails_helper"

# The signed-out rows of the refresh_tables JSON say when each person left this space.
RSpec.describe "Staff dashboard signed-out rows", type: :request do
  include StaffDashboardSpecHelpers
  include ActiveSupport::Testing::TimeHelpers

  around { |example| travel_to(Time.zone.local(2027, 3, 12, 12)) { example.run } }

  let!(:space) { create(:space, name: "MTC") }
  let!(:staff) { sign_in_as(:staff, space: space) }
  let(:earlier) { create(:user, :regular_user) }
  let(:later) { create(:user, :regular_user) }

  def visit(user, ended, where: space)
    create(:lab_session, user: user, space: where, sign_in_time: ended - 1.hour, sign_out_time: ended)
  end

  it "names this space and the end of each person's latest visit to it, the latest first" do
    visit(earlier, 3.hours.ago)
    visit(later, 2.hours.ago)
    visit(earlier, 1.minute.ago, where: create(:space, name: "Elsewhere"))

    get "/staff_dashboard/refresh_tables"

    rows = Nokogiri::HTML(json["signed_out"]).css("tr.add-rows")
    ends = rows.map { |row| row.at_css(".sign_out_time-cell").text.squish }
    expect(ends).to eq(["about 2 hours ago at MTC", "about 3 hours ago at MTC"])
  end
end
