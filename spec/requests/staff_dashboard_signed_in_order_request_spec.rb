# frozen_string_literal: true

require "rails_helper"

# The signed-in rows come latest sign-in first: on the dashboard page, on the search page, in the live broadcast and
# in the refresh_tables JSON.
RSpec.describe "Staff dashboard signed-in order", type: :request, mutant_expression: "Space#with_signed_in_row_data" do
  include StaffDashboardSpecHelpers
  include_context "with test cable adapter"

  let!(:space) { create(:space, name: "MTC") }
  let!(:staff) { sign_in_as(:staff, space: space) }

  # Created, and so numbered, in another order than they signed in.
  let!(:people) do
    ["Middle Person", "Latest Person", "Earliest Person"].index_with { |name| create(:user, :regular_user, name: name) }
  end

  before do
    { "Latest Person" => 10.minutes, "Earliest Person" => 3.hours, "Middle Person" => 1.hour }.each do |name, ago|
      create(:lab_session, user: people[name], space: space, sign_in_time: ago.ago, sign_out_time: 2.hours.from_now)
    end
    # a later visit to another space does not count
    create(:lab_session, user: people["Earliest Person"], sign_in_time: 5.minutes.ago, sign_out_time: 1.minute.ago)
  end

  let(:newest_first) { ["Latest Person", "Middle Person", "Earliest Person"] }

  def names(html)
    Nokogiri::HTML(html).css("tr[data-user-id] td:first-child a").map { |link| link.text.strip }
  end

  it "lists them so on the dashboard page" do
    get "/staff_dashboard"

    expect(names(Nokogiri::HTML(response.body).at_css("#signed-in-table").to_html)).to eq(newest_first)
  end

  it "lists them so on the search page" do
    get "/staff_dashboard/search", params: { query: "nobody" }

    expect(names(Nokogiri::HTML(response.body).at_css("#signed-in-table").to_html)).to eq(newest_first)
  end

  it "lists them so in the live broadcast" do
    stream = StaffDashboardChannel.table_stream(space.id, :en)

    expect { StaffDashboardChannel.broadcast_table_updates(space.id) }
      .to(have_broadcasted_to(stream).from_channel(Turbo::StreamsChannel)
        .with { |html| expect(names(html)).to eq(newest_first) })
  end

  it "lists them so in the refresh_tables JSON" do
    get "/staff_dashboard/refresh_tables"

    listed = Nokogiri::HTML.fragment(json["signed_in"]).css("tr td:first-child a").map { |link| link.text.strip }
    expect(listed).to eq(newest_first)
  end
end
