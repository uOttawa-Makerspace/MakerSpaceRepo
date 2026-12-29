# frozen_string_literal: true

require "rails_helper"

# The popular hours and training attendees reports list every space. What they read per space and weekday must not
# cost queries that grow with the number of spaces; nor must the kit report's buyers with the number of kits.
RSpec.describe "Admin report generator per-space queries",
  type: :request,
  mutant_expression: "Admin::ReportGeneratorController*" do
  include Chunk18Helpers

  let(:march_10) { Time.utc(2026, 3, 10, 15, 0, 0) }
  let(:range) { { start_date: "2026-03-01", end_date: "2026-03-31" } }

  before { c18_sign_in(:admin) }

  def add_space_with_popular_hours
    space = create(:space)
    [1, 3, 5].each do |day|
      [9, 10].each { |hour| create(:popular_hour, space: space, day: day, hour: hour, mean: day + (hour / 10.0)) }
    end
    space
  end

  def add_space_with_attendee
    space = create(:space)
    training = create(:training)
    session = create(:training_session, space: space, training: training, created_at: march_10)
    create(:certification, user: create(:user, :student), training_session: session, training: training, space: space,
                           created_at: march_10)
    space
  end

  describe "popular hours", mutant_expression: "Admin::ReportGeneratorController#index" do
    def popular_hours_queries
      count_queries { get admin_report_generator_index_path, params: { report_type: "popular_hours" } }
    end

    it "draws a chart per weekday with rows, with the hours in order" do
      space = create(:space, name: "Chart Space")
      create(:popular_hour, space: space, day: 2, hour: 11, mean: 4.0)
      create(:popular_hour, space: space, day: 2, hour: 9, mean: 2.0)
      create(:popular_hour, space: space, day: 2, hour: 10, mean: 3.0)

      get admin_report_generator_index_path, params: { report_type: "popular_hours" }

      expect(response.body).to include("data: [2.0, 3.0, 4.0]")
      expect(response.body).to include('id="Chart-Space-2"')
      expect(response.body).not_to include('id="Chart-Space-1"')
    end

    it "runs the same number of queries for more spaces" do
      2.times { add_space_with_popular_hours }
      popular_hours_queries # the first request also warms caches
      few = popular_hours_queries
      2.times { add_space_with_popular_hours }
      many = popular_hours_queries

      expect(many).to eq(few)
    end
  end

  describe "training attendees", mutant_expression: "Admin::ReportGeneratorController#index" do
    def attendees_queries
      count_queries { get admin_report_generator_index_path, params: range.merge(report_type: "training_attendees") }
    end

    it "lists each space's attendees by training session, oldest first, and leaves out spaces with none" do
      space = create(:space, name: "Busy Space")
      create(:space, name: "Quiet Space")
      training = create(:training, name_en: "Welding")
      older = create(:training_session, space: space, training: training, created_at: march_10)
      newer = create(:training_session, space: space, training: training, created_at: march_10)
      older.update_columns(updated_at: march_10)
      newer.update_columns(updated_at: march_10 + 1.day)
      first = create(:user, :student, name: "First Attendee")
      second = create(:user, :student, name: "Second Attendee")
      create(:certification, user: first, training_session: older, training: training, space: space, created_at: march_10)
      create(:certification, user: second, training_session: newer, training: training, space: space, created_at: march_10)

      get admin_report_generator_index_path, params: range.merge(report_type: "training_attendees")

      expect(response.body).to include("Busy Space - 2 attendees")
      expect(response.body).not_to include("Quiet Space -")
      expect(response.body.index("First Attendee")).to be < response.body.index("Second Attendee")
    end

    it "runs the same number of queries for more spaces" do
      2.times { add_space_with_attendee }
      attendees_queries # the first request also warms caches
      few = attendees_queries
      2.times { add_space_with_attendee }
      many = attendees_queries

      expect(many).to eq(few)
    end
  end

  describe "kit purchased", mutant_expression: "Admin::ReportGeneratorController#index" do
    def kit_of(name, deleted: false)
      user = create(:user, name: name)
      create(:project_kit, user: user, created_at: march_10)
      user.soft_delete! if deleted
      user
    end

    def show_kits = get(admin_report_generator_index_path, params: range.merge(report_type: "kit_purchased"))

    def buyer_cells = response.parsed_body.css("table tr td:nth-child(2)")

    def profile_links(user) = buyer_cells.css("a[href='#{user_path(user.username)}']")

    it "names a buyer whose account is deleted, marked and without a link to the profile" do
      gone = kit_of("Gone Buyer", deleted: true)

      show_kits

      expect(response).to have_http_status(:ok)
      expect(buyer_cells.map { |cell| cell.text.strip }).to eq(["Gone Buyer (deleted account)"])
      expect(profile_links(gone)).to be_empty
    end

    it "links a live buyer to the profile" do
      buyer = kit_of("Kit Buyer")

      show_kits

      expect(profile_links(buyer).map(&:text)).to eq(["Kit Buyer"])
    end

    it "leaves the buyer blank for a kit without a user" do
      kit_of("Nobody")
      ProjectKit.update_all(user_id: nil)

      show_kits

      expect(response).to have_http_status(:ok)
      expect(buyer_cells.map { |cell| cell.text.strip }).to eq([""])
    end

    it "runs the same number of queries for more kits" do
      kit_of("One")
      kit_of("Two", deleted: true)
      show_kits # the first request also warms caches
      few = count_queries { show_kits }
      kit_of("Three")
      kit_of("Four", deleted: true)
      kit_of("Five")
      many = count_queries { show_kits }

      expect(response).to have_http_status(:ok)
      expect(many).to eq(few)
    end
  end
end
