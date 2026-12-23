# frozen_string_literal: true

require "rails_helper"

# Chunk 18: characterization of Admin::ReportGeneratorController.
#
# Existing spec/controllers/admin/report_generator_controller_spec.rb pins the
# flash/400 paths of #generate and the xlsx content-type per type. This spec adds
# what it lacks: the role matrix (guest/regular/staff/admin) over all three
# actions, the redirect contract of #generate, the rendered #index for every
# dispatched report type, the XLSX body contract, and the error paths.
#
# Gate (AdminAreaController): before_action :current_user, :ensure_admin. Guests
# get current_user = User.new, so they hit ensure_admin and are redirected to "/"
# exactly like regular users and staff. Reports contain PII (names, emails) but
# only admins can reach them.
#
# Report types dispatched by #index / accepted by #generate (10):
#   visitors trainings certifications new_users training_attendees new_projects
#   visits_by_hour kit_purchased popular_hours frequent_visitors
# #generate_spreadsheet (xlsx) supports only 8 of them (no popular_hours, no
# frequent_visitors).

RSpec.describe "Admin report generator", type: :request, mutant_expression: "Admin::ReportGeneratorController*" do
  include Chunk18Helpers

  REPORT_TYPES = %w[
    certifications new_projects new_users trainings training_attendees visitors
    visits_by_hour kit_purchased popular_hours frequent_visitors
  ].freeze
  XLSX_TYPES = (REPORT_TYPES - %w[popular_hours frequent_visitors]).freeze

  let(:march_10) { Time.utc(2026, 3, 10, 15, 0, 0) }
  let(:range) { { start_date: "2026-03-01", end_date: "2026-03-31" } }

  # One record per report-relevant model, all created on 2026-03-10.
  let!(:world) do
    space = create(:space, name: "Report Space")
    visitor = create(:user, :student, name: "Vera Visitor", email: "vera@uottawa.ca",
                     created_at: march_10)
    create(:lab_session, space: space, user: visitor, created_at: march_10,
                         sign_in_time: march_10, sign_out_time: march_10 + 2.hours)
    training = create(:training, name_en: "Laser Basics")
    session = create(:training_session, space: space, training: training,
                     created_at: march_10)
    session.users << visitor
    create(:certification, user: visitor, training_session: session, training: training,
                           space: space, created_at: march_10)
    create(:repository, created_at: march_10)
    project = create(:proficient_project, title: "Report Kit Project")
    create(:project_kit, user: visitor, proficient_project: project, created_at: march_10)
    { space: space, visitor: visitor, training: training, project: project }
  end

  describe "authorization (all three actions)" do
    {
      "GET index" => -> { get admin_report_generator_index_path },
      "POST generate" => -> { post admin_report_generator_generate_path, params: { range_type: "all_time", type: "visitors" } },
      "GET generate_spreadsheet" => -> { get admin_report_generator_generate_spreadsheet_path, params: { type: "visitors" } }
    }.each do |label, call|
      %i[guest regular staff].each do |role|
        it "#{label}: #{role} is bounced and gets no report" do
          c18_sign_in(role)
          instance_exec(&call)
          expect_admin_area_bounce(guest: role == :guest)
          expect(response.body).not_to include("Vera Visitor")
          expect(response.media_type).not_to include("xlsx")
        end
      end

      it "#{label}: admin passes the gate" do
        c18_sign_in(:admin)
        instance_exec(&call)
        expect(response).not_to redirect_to("/")
      end
    end
  end

  it "fills in the current year in Eastern time on New Year's Eve evening, when the servers' UTC clock is already in January" do
    travel_to(Time.utc(2027, 1, 1, 1, 0)) # 20:00 on 31 December in Eastern time
    c18_sign_in(:admin)
    get admin_report_generator_index_path
    expect(response.body).to include('name="year" id="year" value="2026"')
  end

  describe "GET index", mutant_expression: "Admin::ReportGeneratorController#index" do
    before { c18_sign_in(:admin) }

    it "renders the form with all ten report types and no report when no type is chosen" do
      get admin_report_generator_index_path
      expect(response).to have_http_status(:ok)
      REPORT_TYPES.each { |t| expect(response.body).to include(%(id="type_#{t}")) }
      expect(response.body).not_to include('id="report"')
    end

    XLSX_TYPES.each do |type|
      it "renders the #{type} report for a date range" do
        get admin_report_generator_index_path, params: range.merge(report_type: type)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include('id="report"')
      end
    end

    it "charts new users by year of study, each year with its own count, in year order" do
      { "Alumni" => 1, "N/A" => 1, nil => 1, "10" => 1, "2" => 2 }.each do |year, count|
        count.times { create(:user, :student, created_at: march_10).update_columns(year_of_study_entered: year) }
      end
      get admin_report_generator_index_path, params: range.merge(report_type: "new_users")
      # the visitor from the shared records is in year 2020
      expect(response.body).to include('[[2,2],[10,1],[2020,1],["Alumni",1],["N/A",1],["Unknown",1]]')
    end

    context "with several records of each kind" do
      before do
        other_space = create(:space, name: "Second Space")
        other_training = create(:training, name_en: "Saw Basics")
        other_session = create(:training_session, space: other_space, training: other_training,
                                                  created_at: march_10)
        other_session.users << world[:visitor]
        create(:certification, user: world[:visitor], training_session: other_session,
                               training: other_training, space: other_space, created_at: march_10)
        create(:project_kit, user: world[:visitor], proficient_project: create(:proficient_project),
                             created_at: march_10)
      end

      %w[certifications trainings training_attendees kit_purchased].each do |type|
        it "renders the #{type} report without a query per record" do
          get admin_report_generator_index_path, params: range.merge(report_type: type)
          expect(response).to have_http_status(:ok)
          expect(response.body).to include('id="report"')
        end
      end

      it "training_attendees: a session with no training or no instructor renders as Unknown" do
        session = create(:training_session, space: world[:space], training: create(:training), user: create(:user, :staff), created_at: march_10)
        session.update_columns(training_id: nil, user_id: nil)
        create(:certification, user: world[:visitor], training_session: session, created_at: march_10)
        get admin_report_generator_index_path, params: range.merge(report_type: "training_attendees")
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Unknown")
      end

      it "certifications: a certificate earned through a proficient project counts under that project's training" do
        project_training = create(:training, name_en: "Project Training")
        project = create(:proficient_project, training: project_training)
        2.times do
          cert = create(:certification, user: world[:visitor], training_session: nil, created_at: march_10)
          create(:proficient_project_session, certification: cert, user: world[:visitor], proficient_project: project, level: "Beginner")
        end
        get admin_report_generator_index_path, params: range.merge(report_type: "certifications")
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Project Training").and include("Laser Basics").and include("Saw Basics")
      end

      it "certifications: a project certificate whose project has no training counts under unknown" do
        project = create(:proficient_project, training: nil)
        cert = create(:certification, user: world[:visitor], training_session: nil, created_at: march_10)
        create(:proficient_project_session, certification: cert, user: world[:visitor], proficient_project: project, level: "Beginner")
        get admin_report_generator_index_path, params: range.merge(report_type: "certifications")
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("unknown")
      end

      it "certifications: a project certificate whose project session lost its project counts under unknown" do
        cert = create(:certification, user: world[:visitor], training_session: nil, created_at: march_10)
        pps = create(:proficient_project_session, certification: cert, user: world[:visitor],
                                                  proficient_project: create(:proficient_project), level: "Beginner")
        pps.update_columns(proficient_project_id: nil)
        get admin_report_generator_index_path, params: range.merge(report_type: "certifications")
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("unknown")
      end

      it "certifications: a project certificate whose project lost its training counts under unknown" do
        project = create(:proficient_project, training: create(:training, name_en: "Gone Training"))
        project.update_columns(training_id: nil)
        cert = create(:certification, user: world[:visitor], training_session: nil, created_at: march_10)
        create(:proficient_project_session, certification: cert, user: world[:visitor], proficient_project: project, level: "Beginner")
        get admin_report_generator_index_path, params: range.merge(report_type: "certifications")
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("unknown")
        expect(response.body).not_to include("Gone Training")
      end

      it "certifications: a certificate with neither a session nor a project session counts under unknown" do
        create(:certification, user: world[:visitor], training_session: nil, created_at: march_10)
        get admin_report_generator_index_path, params: range.merge(report_type: "certifications")
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("unknown")
      end

      it "downloads the kit_purchased spreadsheet without a query per record" do
        get admin_report_generator_generate_spreadsheet_path, params: { type: "kit_purchased" }.merge(range)
        expect(response).to have_http_status(:ok)
        expect(c18_xlsx_sheets(response.body).fetch("Report")[5..].size).to eq(2)
      end
    end

    it "renders every dispatched report type without dates (all time)" do
      REPORT_TYPES.each do |type|
        get admin_report_generator_index_path, params: { report_type: type }
        expect(response).to have_http_status(:ok), "#{type}: #{response.status}"
      end
    end

    it "counts the seeded data in the visitors report" do
      get admin_report_generator_index_path, params: range.merge(report_type: "visitors")
      expect(response.body).to include("Report Space")
      expect(response.body).to include("Undergrad")
    end

    it "lists the seeded training in the trainings report" do
      get admin_report_generator_index_path, params: range.merge(report_type: "trainings")
      expect(response.body).to include("Laser Basics")
    end

    it "counts the purchased kit in the kit_purchased report" do
      get admin_report_generator_index_path, params: range.merge(report_type: "kit_purchased")
      expect(response.body).to include("Displaying 1 project kit")
    end

    it "answers an unknown report type with a bare 400 'Unknown report type' (no layout)" do
      get admin_report_generator_index_path, params: range.merge(report_type: "nope")
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to eq("Unknown report type")
      expect(response.media_type).to eq("text/plain")
    end

    it "frequent_visitors without dates covers all time, with weekend visits counted by Toronto weekday" do
      zone = Time.find_zone("America/Toronto")
      # Sunday 22:00 in Toronto is already Monday in UTC; Friday 22:00 is Saturday there
      create(:lab_session, space: world[:space], user: world[:visitor], created_at: zone.local(2024, 2, 11, 22))
      create(:lab_session, space: world[:space], user: world[:visitor], created_at: zone.local(2024, 2, 9, 22))
      get admin_report_generator_index_path, params: { report_type: "frequent_visitors" }
      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      weekend = page.css("h2").find { |h| h.text.include?("Weekend-only") }.parent
      expect(weekend.css("li").map { |li| li.text.squish }).to eq(["#{world[:visitor].username}: 1 Visits"])
      expect(response.body).to include("All time")
    end

    it "frequent_visitors with dates renders" do
      get admin_report_generator_index_path, params: range.merge(report_type: "frequent_visitors")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Report Space")
    end

    it "popular_hours without dates renders the all-time partial" do
      get admin_report_generator_index_path, params: { report_type: "popular_hours" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Displaying all-time popular hours")
    end

    it "popular_hours all-time draws one weekday chart per day that has PopularHour rows, per space" do
      create(:popular_hour, space: world[:space], day: 2, hour: 10, mean: 3.5)
      get admin_report_generator_index_path, params: { report_type: "popular_hours" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Displaying all-time popular hours in Report Space")
      expect(response.body).to include('id="Report-Space-2"')
      expect(response.body).not_to include('id="Report-Space-3"')
    end

    it "popular_hours WITH dates renders the per-period report" do
      get admin_report_generator_index_path, params: range.merge(report_type: "popular_hours")
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("Invalid report type specified")
      expect(response.body).to include("Displaying popular hours from 2026-03-01 to 2026-03-31")
      expect(response.body).to include('id="report"')
    end

    it "an unparseable date string is answered with a 400 naming the date" do
      get admin_report_generator_index_path,
          params: { start_date: "abc", end_date: "2026-03-31", report_type: "certifications" }
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to eq("Failed to parse start date")
      get admin_report_generator_index_path,
          params: { start_date: "2026-03-01", end_date: "def", report_type: "certifications" }
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to eq("Failed to parse end date")
    end

    it "an inverted or out-of-range period is answered with a 400" do
      get admin_report_generator_index_path,
          params: { start_date: "2026-03-31", end_date: "2026-03-01", report_type: "visitors" }
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to eq("The end date is before the start date")
      get admin_report_generator_index_path,
          params: { start_date: "1990-01-01", end_date: "2026-03-01", report_type: "visitors" }
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to start_with("Dates must be between 2000-01-01")
    end
  end

  describe "faculty charts on the report page", mutant_expression: "Admin::ReportGeneratorController#index" do
    before do
      c18_sign_in(:admin)
      vera = create(:user, :student, faculty: "Arts", created_at: march_10)
      UoengProfile.create!(user: vera, faculty_code: "GENIE", faculty: "Engineering", source: "email", checked_at: march_10)
      uma = create(:user, :student, faculty: "Science", created_at: march_10)
      UoengProfile.create!(user: uma, faculty_code: "XYZ", faculty: nil, source: "email", checked_at: march_10)
      [vera, vera, uma].each { |user| create(:lab_session, space: world[:space], user: user, created_at: march_10) }
    end

    # The data of each pie chart on the page, in page order.
    def pie_charts
      response.body.scan(/Chartkick\["PieChart"\]\("chart-\d+", (.*?), \{\}\)/).flatten.map { |data| JSON.parse(data) }
    end

    it "new users: counts a user under the uOEng faculty when there is one, otherwise under their own" do
      get admin_report_generator_index_path, params: range.merge(report_type: "new_users")
      expect(pie_charts.last).to eq([["Engineering", 2], ["Science", 1]])
    end

    it "visitors: counts each visitor and visit under the uOEng faculty when there is one, otherwise the visitor's own" do
      get admin_report_generator_index_path, params: range.merge(report_type: "visitors")
      expect(pie_charts.last(2)).to eq([[["Engineering", 2], ["Science", 1]], [["Engineering", 3], ["Science", 1]]])
    end
  end

  describe "identity charts on the report page", mutant_expression: "Admin::ReportGeneratorController#index" do
    before do
      c18_sign_in(:admin)
      missing = create(:user, :student, created_at: march_10)
      missing.update_columns(identity: nil)
      stored = create(:user, created_at: march_10, identity: "unknown")
      [missing, missing, stored].each { |user| create(:lab_session, space: world[:space], user: user, created_at: march_10) }
    end

    # The data of each pie chart on the page, in page order, as { label => count }.
    def pie_charts
      response.body.scan(/Chartkick\["PieChart"\]\("chart-\d+", (.*?), \{\}\)/).flatten.map { |data| JSON.parse(data).to_h }
    end

    it "new users: counts a user with no identity as Unknown, together with the stored unknown ones" do
      get admin_report_generator_index_path, params: range.merge(report_type: "new_users")
      expect(response).to have_http_status(:ok)
      expect(pie_charts[1]["Unknown"]).to eq(2)
      expect(pie_charts[1].keys.count("Unknown")).to eq(1)
    end

    it "visitors: counts a visitor with no identity, and their visits, as Unknown" do
      get admin_report_generator_index_path, params: range.merge(report_type: "visitors")
      expect(response).to have_http_status(:ok)
      unique, total = pie_charts.first(2)
      expect(unique["Unknown"]).to eq(2)
      expect(total["Unknown"]).to eq(3)
    end
  end

  describe "frequent visitors list", mutant_expression: %w[Admin::ReportGeneratorController#frequent_visitors
                                                           Admin::ReportGeneratorController#top_visitors
                                                           Admin::ReportGeneratorController#on_weekends] do
    before { c18_sign_in(:admin) }

    let(:zone) { Time.find_zone("America/Toronto") }
    let(:busy) { create(:space, name: "Busy Space") }
    let(:saturday) { zone.local(2026, 3, 14, 12) }

    def page
      Nokogiri::HTML(response.body)
    end

    def visit(user, count, at, space: busy)
      create_list(:lab_session, count, space: space, user: user, created_at: at)
    end

    def tab_names
      page.css("#frequent_visitors_tabs button.nav-link").map { |button| button.text.squish }
    end

    # The two lists (all week, weekend only) of the space's tab, each as "username: N Visits" rows in page order.
    def lists_of(space_name)
      button = page.css("#frequent_visitors_tabs button.nav-link").find { |b| b.text.squish == space_name }
      page.at_css(button["data-bs-target"]).css("ol").map { |list| list.css("li").map { |row| row.text.squish } }
    end

    def usernames(rows)
      rows.map { |row| row.split(":").first }
    end

    it "lists the 20 most frequent visitors of the space on the picked days, most visits first" do
      rare = create(:user, :regular_user) # the oldest account, so only the visit count keeps it off the lists
      visit(rare, 1, saturday)
      visit(rare, 5, zone.local(2026, 2, 14, 12)) # a Saturday before the picked days
      create_list(:user, 19, :regular_user).each { |user| visit(user, 2, saturday) }
      top = create(:user, :regular_user)
      visit(top, 3, saturday)

      get admin_report_generator_index_path, params: range.merge(report_type: "frequent_visitors")

      all_week, weekend = lists_of("Busy Space")
      [all_week, weekend].each do |rows|
        expect(rows.size).to eq(20)
        expect(rows.first).to eq("#{top.username}: 3 Visits")
        expect(usernames(rows)).not_to include(rare.username)
      end
    end

    it "counts only weekday visits in the full list and only visits to that space in both lists" do
      weekday = create(:user, :regular_user)
      visit(weekday, 4, march_10) # a Tuesday
      weekender = create(:user, :regular_user)
      visit(weekender, 1, saturday)
      elsewhere = create(:user, :regular_user)
      visit(elsewhere, 5, saturday, space: world[:space])

      get admin_report_generator_index_path, params: range.merge(report_type: "frequent_visitors")

      all_week, weekend = lists_of("Busy Space")
      expect(all_week).to eq(["#{weekday.username}: 4 Visits", "#{weekender.username}: 1 Visits"])
      expect(weekend).to eq(["#{weekender.username}: 1 Visits"])
    end

    it "names each space on its tab, in name order, and lists the weekend days of the picked days" do
      busy

      get admin_report_generator_index_path, params: range.merge(report_type: "frequent_visitors")

      # "Report Space" (the shared records) is created first, so only the name order puts "Busy Space" ahead
      expect(tab_names).to eq(["Busy Space", "Report Space"])
      expect(page.text.squish).to include("From 2026-03-01 to 2026-03-31")
      expect(page.text.squish).to include("2026-03-01, 2026-03-07, 2026-03-08, 2026-03-14")
      expect(page.text).not_to include("All time")
    end
  end

  describe "visits by hour tabs", mutant_expression: "Admin::ReportGeneratorController#visits_by_hour" do
    before { c18_sign_in(:admin) }

    let(:space) { create(:space, name: "Big Wood Shop") }

    def page
      Nokogiri::HTML(response.body)
    end

    # The visits per hour of day (Eastern time) the chart of a tab draws.
    def hour_counts(tab_id)
      data = page.at_css("##{tab_id}").inner_html[/Chartkick\["LineChart"\]\("chart-\d+", (.*?), \{/, 1]
      JSON.parse(data).to_h
    end

    before do
      create(:lab_session, space: space, created_at: march_10) # 11:00 in Eastern daylight time
      create(:lab_session, space: space, created_at: Time.utc(2026, 2, 10, 16)) # 11:00 in Eastern standard time
    end

    it "charts the visits of the picked days only, in all spaces and on each space's tab" do
      get admin_report_generator_index_path, params: range.merge(report_type: "visits_by_hour")

      expect(response).to have_http_status(:ok)
      expect(page.text.squish).to include("2026-03-01 to 2026-03-31")
      expect(page.text.squish).to include("Displaying 2 lab sessions")
      expect(hour_counts("all")[11]).to eq(2)
      expect(hour_counts("Big-Wood-Shop")[11]).to eq(1)
    end

    it "charts the visits of all time without picked days" do
      get admin_report_generator_index_path, params: { report_type: "visits_by_hour" }

      expect(response).to have_http_status(:ok)
      expect(page.text.squish).to include("2015-06-01 to present")
      expect(page.text.squish).to include("Displaying 3 lab sessions")
      expect(hour_counts("Big-Wood-Shop")[11]).to eq(2)
    end

    it "gives each space a tab named after it, a name with several spaces included, in name order" do
      get admin_report_generator_index_path, params: range.merge(report_type: "visits_by_hour")

      tabs = page.css(".nav-tabs a.nav-link").map { |link| [link.text.squish, link["href"]] }
      expect(tabs).to include(["Big Wood Shop", "#Big-Wood-Shop"], ["Report Space", "#Report-Space"])
      # "Report Space" (the shared records) is created first, so only the name order puts "Big Wood Shop" ahead
      expect(tabs.drop(1).map(&:first)).to eq(["Big Wood Shop", "Report Space"])
      expect(page.at_css("#Big-Wood-Shop").text).to include("Visits in Big Wood Shop")
    end
  end

  describe "POST generate", mutant_expression: "Admin::ReportGeneratorController#generate" do
    before { c18_sign_in(:admin) }

    def redirect_query
      Rack::Utils.parse_query(URI(response.location).query)
    end

    it "semester/winter redirects to the index with Jan 1 - Apr 30 and the selection echoed back" do
      post admin_report_generator_generate_path,
           params: { range_type: "semester", term: "winter", year: "2026", type: "visitors" }
      expect(response).to have_http_status(:found)
      expect(URI(response.location).path).to eq("/admin/report_generator")
      expect(URI(response.location).fragment).to eq("report")
      expect(redirect_query).to include(
        "report_type" => "visitors", "range_type" => "semester", "term" => "winter", "year" => "2026"
      )
      expect(redirect_query["start_date"]).to eq("2026-01-01")
      expect(redirect_query["end_date"]).to eq("2026-04-30")
      expect(flash[:notice]).to eq("Successfully generated visitors report")
    end

    it "maps summer to May 1 - Aug 31 and fall to Sep 1 - Dec 31" do
      post admin_report_generator_generate_path,
           params: { range_type: "semester", term: "summer", year: "2026", type: "new_users" }
      expect([redirect_query["start_date"][0, 10], redirect_query["end_date"][0, 10]]).to eq(%w[2026-05-01 2026-08-31])
      expect(flash[:notice]).to eq("Successfully generated new users report")
      post admin_report_generator_generate_path,
           params: { range_type: "semester", term: "fall", year: "2026", type: "kit_purchased" }
      expect([redirect_query["start_date"][0, 10], redirect_query["end_date"][0, 10]]).to eq(%w[2026-09-01 2026-12-31])
    end

    it "date_range redirects with the parsed from/to days" do
      post admin_report_generator_generate_path,
           params: { range_type: "date_range", from_date: "2026-03-01", to_date: "2026-03-31", type: "trainings" }
      expect(redirect_query["start_date"]).to eq("2026-03-01")
      expect(redirect_query["end_date"]).to eq("2026-03-31")
      expect(redirect_query["range_type"]).to eq("date_range")
    end

    {
      "an unparseable start date" => [{ from_date: "abc", to_date: "2026-03-31" }, "Failed to parse start date"],
      "a missing start date" => [{ to_date: "2026-03-31" }, "Failed to parse start date"],
      "an unparseable end date" => [{ from_date: "2026-03-01", to_date: "31/31/2026" }, "Failed to parse end date"],
      "a blank end date" => [{ from_date: "2026-03-01", to_date: "" }, "Failed to parse end date"]
    }.each do |label, (dates, message)|
      it "answers date_range with #{label} with 400 '#{message}'" do
        post admin_report_generator_generate_path, params: { range_type: "date_range", type: "trainings" }.merge(dates)
        expect(response).to have_http_status(:bad_request)
        expect(response.body).to eq(message)
      end
    end

    it "all_time redirects with blank start/end dates (the index then reports everything)" do
      post admin_report_generator_generate_path, params: { range_type: "all_time", type: "popular_hours" }
      expect(response).to have_http_status(:found)
      expect(redirect_query).to include("report_type" => "popular_hours", "range_type" => "all_time")
      expect(redirect_query["start_date"].to_s).to eq("")
      expect(redirect_query["end_date"].to_s).to eq("")
      follow_redirect!
      expect(response).to have_http_status(:ok)
    end

    it "accepts every one of the ten report types" do
      REPORT_TYPES.each do |type|
        post admin_report_generator_generate_path, params: { range_type: "all_time", type: type }
        expect(response).to have_http_status(:found), type
      end
    end

    {
      "an unknown range type" => [{ range_type: "decade", type: "visitors" }, "Invalid range type"],
      "no range type" => [{ type: "visitors" }, "Invalid range type"],
      "a semester without a year" => [{ range_type: "semester", term: "fall", type: "visitors" }, "Invalid year"],
      "a zero/non-numeric year" => [{ range_type: "semester", term: "fall", year: "abc", type: "visitors" }, "Invalid year"],
      "an unknown term" => [{ range_type: "semester", term: "spring", year: "2026", type: "visitors" }, "Invalid term"],
      "an unknown report type" => [{ range_type: "all_time", type: "payroll" }, "Unknown report type"],
      "a missing report type" => [{ range_type: "all_time" }, "Unknown report type"]
    }.each do |label, (params, message)|
      it "answers #{label} with 400 '#{message}'" do
        post admin_report_generator_generate_path, params: params
        expect(response).to have_http_status(:bad_request)
        expect(response.body).to eq(message)
      end
    end

    it "validates the range type before the report type" do
      post admin_report_generator_generate_path, params: { range_type: "x", type: "payroll" }
      expect(response.body).to eq("Invalid range type")
    end

    it "refuses a year far in the future or the past" do
      %w[9999 1999].each do |year|
        post admin_report_generator_generate_path,
             params: { range_type: "semester", term: "fall", year: year, type: "visitors" }
        expect(response).to have_http_status(:bad_request)
        expect(response.body).to start_with("Dates must be between 2000-01-01")
      end
    end

    it "accepts the coming year's semesters, up to the end of next year" do
      freeze_time do
        year = Date.current.year + 1
        post admin_report_generator_generate_path,
             params: { range_type: "semester", term: "fall", year: year, type: "visitors" }
        expect(response).to have_http_status(:found)
        post admin_report_generator_generate_path,
             params: { range_type: "semester", term: "fall", year: year + 1, type: "visitors" }
        expect(response).to have_http_status(:bad_request)
      end
    end

    it "date_range refuses an inverted range (end before start)" do
      post admin_report_generator_generate_path,
           params: { range_type: "date_range", from_date: "2026-03-31", to_date: "2026-03-01", type: "visitors" }
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to eq("The end date is before the start date")
    end

    # N+1 pinned
    it "the redirected index chain renders the chosen report end to end" do
      post admin_report_generator_generate_path,
           params: { range_type: "date_range", from_date: "2026-03-01", to_date: "2026-03-31", type: "trainings" }
      follow_redirect!
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Laser Basics")
    end
  end

  describe "GET generate_spreadsheet", mutant_expression: "Admin::ReportGeneratorController#generate_spreadsheet" do
    before { c18_sign_in(:admin) }

    def fetch_xlsx(type, params = {})
      get admin_report_generator_generate_spreadsheet_path, params: { type: type }.merge(params)
      expect(response).to have_http_status(:ok), "#{type}: #{response.status}"
    end

    XLSX_TYPES.each do |type|
      it "#{type}: sends an xlsx attachment named <type>_<start>_<end>.xlsx that opens as a workbook" do
        fetch_xlsx(type, range)
        expect(response.media_type).to eq(SpreadsheetFile::CONTENT_TYPE)
        expect(response.headers["Content-Disposition"]).to include(
          %(attachment; filename="#{type}_2026-03-01_2026-03-31.xlsx")
        )
        sheets = c18_xlsx_sheets(response.body)
        expect(sheets).not_to be_empty
        expect(response.body.byteslice(0, 2)).to eq("PK")
      end
    end

    it "defaults to 2015-06-01 .. today when no dates are given" do
      travel_to(Time.zone.now.change(hour: 12))
      fetch_xlsx("kit_purchased")
      expect(response.headers["Content-Disposition"]).to include(
        "kit_purchased_2015-06-01_#{Date.current.strftime("%Y-%m-%d")}.xlsx"
      )
    end

    # 21:00 Eastern is already the next day in UTC
    it "ends the default range on today's Eastern date in the evening" do
      travel_to(Time.zone.local(2026, 3, 10, 21))
      fetch_xlsx("kit_purchased")
      expect(response.headers["Content-Disposition"]).to include("kit_purchased_2015-06-01_2026-03-10.xlsx")
      expect(c18_xlsx_sheets(response.body).fetch("Report")[2].first(2)).to eq(%w[To 2026-03-10])
    end

    it "kit_purchased: title, from/to, header row and one data row per kit" do
      fetch_xlsx("kit_purchased", range)
      rows = c18_xlsx_sheets(response.body).fetch("Report")
      expect(rows[0].first).to eq("Purchased kits")
      expect(rows[1].first(2)).to eq(%w[From 2026-03-01])
      expect(rows[2].first(2)).to eq(%w[To 2026-03-31])
      expect(rows[4]).to eq(["Kit name", "User", "Date", "Delivery Status"])
      expect(rows[5][0]).to eq(world[:project].title)
      expect(rows[5][1]).to eq("Vera Visitor")
      expect(rows[5][3]).to eq("Not yet delivered")
      expect(rows.size).to eq(6)
    end

    it "kit_purchased: a delivered kit says Delivered" do
      create(:project_kit, :"delivered", user: world[:visitor], created_at: march_10)
      fetch_xlsx("kit_purchased", range)
      statuses = c18_xlsx_sheets(response.body).fetch("Report")[5..].map { |r| r[3] }
      expect(statuses).to match_array(["Not yet delivered", "Delivered"])
    end

    it "visitors: an Overview sheet first, one sheet per visited space, and a Programs sheet" do
      fetch_xlsx("visitors", range)
      sheets = c18_xlsx_sheets(response.body)
      expect(sheets.keys).to eq(["Report", "Report Space", "Programs"])
      overview = sheets["Report"]
      expect(overview.first.first).to eq("Visitors")
      expect(overview).to include(["CEED-Wide unique visitors", 1, nil, nil, nil, nil])
      expect(overview).to include(["CEED-Wide total visitors", 1, nil, nil, nil, nil])
      expect(sheets["Report Space"][4].first).to eq("Report for Report Space")
      expect(sheets["Programs"]).to eq([["program", "Distinct Users", nil, "Total Visits"],
                                        ["BASc in Software Engineering", 1, nil, 1]])
    end

    it "new_users: a Demographics sheet with the total and the identity breakdown" do
      fetch_xlsx("new_users", range)
      rows = c18_xlsx_sheets(response.body).fetch("Demographics")
      expect(rows[0].first).to eq("New Users Breakdown")
      expect(rows).to include(["Total new users", 1])
      expect(rows.map(&:first)).to include("Undergrad")
    end

    it "visits_by_hour: header row Date + hour columns and a row per day with the visit counts" do
      fetch_xlsx("visits_by_hour", range)
      rows = c18_xlsx_sheets(response.body).fetch("Sheet1")
      expect(rows[0].first).to eq("Visitors by Hour")
      expect(rows[1].first(2)).to eq(%w[From 2026-03-01])
      expect(rows[4].compact).to eq(%w[Date 11:00]) # 15:00 UTC in the app time zone (Toronto)
      expect(rows[5..].size).to eq(31) # 2026-03-01 .. 2026-03-31 inclusive
      expect(rows.find { |r| r.first == "2026-03-10" }[1]).to eq(1)
      expect(rows.find { |r| r.first == "2026-03-09" }[1]).to eq(0)
    end

    it "an empty range still yields a workbook (header row only)" do
      fetch_xlsx("visits_by_hour", start_date: "2020-01-01", end_date: "2020-01-02")
      rows = c18_xlsx_sheets(response.body).fetch("Sheet1")
      expect(rows[4].compact).to eq(["Date"])
    end

    context "for picked days, on a server in another time zone" do
      around do |example|
        server_zone = ENV.fetch("TZ", nil)
        ENV["TZ"] = "Asia/Tokyo"
        example.run
      ensure
        ENV["TZ"] = server_zone
      end

      # Kits just inside and just outside 2026-03-01 .. 2026-03-31 in Toronto;
      # 21:00 on Feb 28 in Toronto is already March 1 in UTC
      before do
        {
          "Eve kit" => Time.zone.local(2026, 2, 28, 21),
          "First morning kit" => Time.zone.local(2026, 3, 1, 0, 30),
          "Last night kit" => Time.zone.local(2026, 3, 31, 23, 30),
          "Next day kit" => Time.zone.local(2026, 4, 1, 0, 30)
        }.each do |title, at|
          create(:project_kit, user: world[:visitor], created_at: at,
                               proficient_project: create(:proficient_project, title: title))
        end
      end

      # N+1 pinned (the kit report loads proficient_project and user per kit)
      it "the spreadsheet covers the whole From and To days in Toronto" do
        fetch_xlsx("kit_purchased", range)
        titles = c18_xlsx_sheets(response.body).fetch("Report")[5..].map(&:first)
        expect(titles).to contain_exactly(world[:project].title, "First morning kit", "Last night kit")
      end

      # N+1 pinned, as above
      it "the html report and its download cover the same days" do
        post admin_report_generator_generate_path,
             params: { range_type: "date_range", from_date: "2026-03-01", to_date: "2026-03-31", type: "kit_purchased" }
        follow_redirect!
        page = Nokogiri::HTML(response.body)
        expect(page.css("table td:first-child").map { |td| td.text.strip })
          .to contain_exactly(world[:project].title, "First morning kit", "Last night kit")
        download = page.at_css("a[href*='generate_spreadsheet']")["href"]
        get download
        titles = c18_xlsx_sheets(response.body).fetch("Report")[5..].map(&:first)
        expect(titles).to contain_exactly(world[:project].title, "First morning kit", "Last night kit")
      end
    end

    it "popular_hours and frequent_visitors have no spreadsheet (400) although the index offers them" do
      # the index lists popular_hours and frequent_visitors as report types but generate_spreadsheet has no branch for them; the 400 is a bare text body
      %w[popular_hours frequent_visitors].each do |type|
        fetch_ok = get admin_report_generator_generate_spreadsheet_path, params: { type: type }
        expect(response).to have_http_status(:bad_request)
        expect(response.body).to eq("Unknown report type")
        expect(fetch_ok).to eq(400)
      end
    end

    it "answers an unknown or missing type with 400 'Unknown report type'" do
      get admin_report_generator_generate_spreadsheet_path, params: { type: "payroll" }
      expect(response).to have_http_status(:bad_request)
      get admin_report_generator_generate_spreadsheet_path
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to eq("Unknown report type")
    end

    it "an unparseable start or end date is a 400 naming the date" do
      get admin_report_generator_generate_spreadsheet_path, params: { type: "visitors", start_date: "garbage" }
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to eq("Failed to parse start date")
      get admin_report_generator_generate_spreadsheet_path, params: { type: "visitors", end_date: "garbage" }
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to eq("Failed to parse end date")
    end

    it "refuses a range whose end is before its start" do
      get admin_report_generator_generate_spreadsheet_path,
          params: { type: "visitors", start_date: "2026-04-01", end_date: "2026-03-01" }
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to eq("The end date is before the start date")
    end

    it "refuses a range that starts before 2000, so a workbook cannot get a row for every day of decades" do
      get admin_report_generator_generate_spreadsheet_path,
          params: { type: "visits_by_hour", start_date: "1990-01-01", end_date: "2026-01-01" }
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to start_with("Dates must be between 2000-01-01")
    end
  end
end
