# frozen_string_literal: true

require "rails_helper"

# The staff dashboard tables are drawn again on every card tap, once per language, so what they
# read from the database must not grow with the number of people listed.
RSpec.describe "Staff dashboard tables: queries", type: :request do
  include StaffDashboardSpecHelpers
  include_context "with test cable adapter"

  let!(:space) { create(:space, name: "Makerspace") }
  let!(:staff) { sign_in_as(:staff, space: space) }
  let(:training) { create(:training).tap { |training| training.spaces << space } }
  let(:printer) { create(:printer, :Random) }

  # A person in the signed-in table, with everything a row shows.
  def add_signed_in_person
    user = create(:user, :regular_user, flagged: true, flag_message: "; late")
    create(:membership, user: user)
    add_certification(user)
    create(:printer_session, user: user, printer: printer, in_use: true)
    create(:lab_session, user: user, space: space, sign_in_time: 3.days.ago, sign_out_time: 2.days.ago)
    sign_in_session(user, space)
  end

  def add_certification(user)
    session = create(:training_session, training: training, space: space)
    create(:certification, user: user, training_session: session, training: training)
  end

  def add_signed_out_person
    user = create(:user, :regular_user)
    create(:membership, user: user)
    create(:lab_session, user: user, space: space, sign_in_time: 3.hours.ago, sign_out_time: 1.hour.ago)
  end

  # So many more people in each of the two tables.
  def add_people(count)
    count.times do
      add_signed_in_person
      add_signed_out_person
    end
  end

  def page
    get staff_dashboard_index_path
    expect(response).to have_http_status(:ok)
  end

  def broadcast
    StaffDashboardChannel.broadcast_table_updates(space.id)
  end

  # What the block's reads come to with two people in each table, and then with five.
  def with_two_and_five_people
    add_people(2)
    page # the first request of a session reads more than the ones after it
    few = yield
    add_people(3)
    [few, yield]
  end

  def visit_counts(&)
    selects_on("lab_sessions", &).grep(/COUNT/)
  end

  it "counts no one's visits with a query of their own, on the page" do
    few, many = with_two_and_five_people { visit_counts { page }.size }

    expect(many).to eq(few)
  end

  it "counts no one's visits with a query of their own, in the broadcast to both languages" do
    few, many = with_two_and_five_people { visit_counts { broadcast }.size }

    expect(many).to eq(few)
  end

  # The search page and the refresh_tables JSON list the signed-out people too.
  def search_page
    get staff_dashboard_search_path, params: { query: "nobody-by-this-name" }
    expect(response).to have_http_status(:ok)
  end

  def refresh_json
    get "/staff_dashboard/refresh_tables"
    expect(json["signed_out"]).to include("table-js-signed-out")
  end

  # What the block's reads come to with two people in the signed-out table, and then with five.
  def with_two_and_five_signed_out
    2.times { add_signed_out_person }
    yield # the first request of a session reads more than the ones after it
    few = yield
    3.times { add_signed_out_person }
    [few, yield]
  end

  { search_page: "on the search page", refresh_json: "in the refresh_tables JSON" }.each do |listing, where|
    it "reads the memberships of the signed-out table in as many queries for many people as for few, #{where}" do
      few, many = with_two_and_five_signed_out { membership_reads { send(listing) }.size }

      expect(many).to eq(few)
    end

    it "asks no more of the database for many signed-out people than for few, #{where}" do
      few, many = with_two_and_five_signed_out { count_queries(cached: true) { send(listing) } }

      expect(many).to eq(few)
    end
  end

  # Someone the search finds, with a certificate of each kind.
  def add_found_person
    user = create(:user, :regular_user, name: "Findable Person #{User.count}")
    add_certification(user)
    add_project_certification(user)
  end

  def add_project_certification(user)
    certification = create(:certification, user: user, training_session: nil, training: nil)
    project = create(:proficient_project, training: training)
    create(:proficient_project_session, user: staff, certification: certification, proficient_project: project)
  end

  def search_for_findable
    get staff_dashboard_search_path, params: { query: "Findable" }
    expect(response).to have_http_status(:ok)
  end

  # The queries of the search page with two of these people, and then with five.
  def queries_of_search_with(add)
    2.times { send(add) }
    search_for_findable # the first request of a session reads more than the ones after it
    few = count_queries(cached: true) { search_for_findable }
    3.times { send(add) }
    [few, count_queries(cached: true) { search_for_findable }]
  end

  def add_certified_signed_in_person
    add_project_certification(add_signed_in_person.user)
  end

  it "asks no more of the database for many people inside than for few, on the search page" do
    few, many = queries_of_search_with(:add_certified_signed_in_person)

    expect(many).to eq(few)
  end

  it "asks no more of the database for many results than for few, on the search page" do
    few, many = queries_of_search_with(:add_found_person)

    expect(many).to eq(few)
  end

  def membership_reads(&)
    selects_on("memberships", "membership_tiers", &)
  end

  it "reads the memberships of both tables in as many queries for many people as for few, on the page" do
    few, many = with_two_and_five_people { membership_reads { page }.size }

    expect(many).to eq(few)
  end

  it "reads the memberships of both tables in as many queries for many people as for few, in the broadcast" do
    few, many = with_two_and_five_people { membership_reads { broadcast }.size }

    expect(many).to eq(few)
  end

  it "reads no membership tier when no one has a membership" do
    sign_in_session(create(:user, :regular_user), space)

    expect(selects_on("membership_tiers") { broadcast }).to be_empty
  end

  def printer_reads(&)
    selects_on("printer_sessions", "printers", "printer_types", &)
  end

  it "reads everyone's printers in as many queries for many people as for few, on the page" do
    few, many = with_two_and_five_people { printer_reads { page }.size }

    expect(many).to eq(few)
  end

  it "reads everyone's printers in as many queries for many people as for few, in the broadcast" do
    few, many = with_two_and_five_people { printer_reads { broadcast }.size }

    expect(many).to eq(few)
  end

  it "asks no more of the database for many people than for few, on the page" do
    few, many = with_two_and_five_people { count_queries(cached: true) { page } }

    expect(many).to eq(few)
  end

  it "asks no more of the database for many people than for few, in the broadcast to both languages" do
    few, many = with_two_and_five_people { count_queries(cached: true) { broadcast } }

    expect(many).to eq(few)
  end
end
