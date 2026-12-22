# frozen_string_literal: true

require "rails_helper"

# The one volunteer hours page left: the hours per volunteer, for staff. The volunteer area's gate
# (`volunteer_access`) runs first, then the staff gate.
RSpec.describe "Volunteer hours per user (HTTP contract)", type: :request, mutant_expression: "VolunteerHoursController*" do
  let(:task) { create(:volunteer_task, title: "booth") }
  let(:owner) { create(:user, :volunteer_with_volunteer_program) }
  let(:other_volunteer) { create(:user, :volunteer_with_volunteer_program) }

  def make_hour(user: owner, approval: nil, total_time: 3)
    create(:volunteer_hour, user: user, volunteer_task: task, approval: approval, total_time: total_time)
  end

  describe "who may open it", mutant_expression: "VolunteerHoursController#volunteer_hour_per_user" do
    it "sends a guest to sign in" do
      get volunteer_hour_per_user_volunteer_hours_path
      expect(response.location).to include("/login")
    end

    %i[volunteer inactive].each do |role|
      it "refuses a #{role}: home with the no-access message" do
        vol_sign_in_as(role)
        get volunteer_hour_per_user_volunteer_hours_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end
    end

    %i[regular role_only].each do |role|
      it "refuses a #{role} user at the volunteer area's gate" do
        vol_sign_in_as(role)
        get volunteer_hour_per_user_volunteer_hours_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You cannot access this area.")
      end
    end

    %i[staff admin].each do |role|
      it "shows it to #{role}" do
        make_hour(approval: true)
        vol_sign_in_as(role)
        get volunteer_hour_per_user_volunteer_hours_path
        expect(response).to have_http_status(:ok)
        expect(Nokogiri::HTML(response.body).css("td.username").map { |cell| cell.text.squish })
          .to eq([owner.name.titleize])
      end
    end
  end

  describe "volunteer_hour_per_user header figures and member list",
    mutant_expression: "VolunteerHoursController#volunteer_hour_per_user" do
    def per_user_page
      get volunteer_hour_per_user_volunteer_hours_path
      Nokogiri::HTML(response.body)
    end

    def header_lines(page)
      page.css("h5").map { |h| h.text.squish }
    end

    before { vol_sign_in_as(:staff) }

    it "shows zero hours and no member table when nobody logged hours" do
      page = per_user_page
      expect(header_lines(page)).to include(
        a_string_including("requested until now: 0.0 hours"),
        a_string_including("approved until now: 0.0 hours"),
        a_string_including("rejected until now: 0.0 hours")
      )
      expect(page.css("td.username")).to be_empty
      expect(page.css("#query")).to be_empty
    end

    it "shows the requested, approved and rejected totals of every hour, and the number of volunteers" do
      make_hour(approval: true, total_time: 2)
      make_hour(approval: true, total_time: 1.5)
      make_hour(user: other_volunteer, approval: false, total_time: 4)
      make_hour(user: other_volunteer, approval: nil, total_time: 8)
      create(:user, :volunteer_with_volunteer_program)
      lines = header_lines(per_user_page)
      expect(lines).to include(
        "Total number of Volunteers: 3",
        "Total volunteer hours requested until now: 15.5 hours",
        "Total volunteer hours approved until now: 3.5 hours",
        "Total volunteer hours rejected until now: 4.0 hours"
      )
    end

    it "shows each total as a decimal when hours are fractional and 0.0 for a state without hours" do
      make_hour(approval: true, total_time: 0.25)
      make_hour(approval: nil, total_time: 1.75)
      lines = header_lines(per_user_page)
      expect(lines).to include(
        "Total volunteer hours requested until now: 2.0 hours",
        "Total volunteer hours approved until now: 0.25 hours",
        "Total volunteer hours rejected until now: 0.0 hours"
      )
    end

    it "counts only rejected hours as rejected and shows 0.0 approved" do
      make_hour(approval: false, total_time: 2.5)
      lines = header_lines(per_user_page)
      expect(lines).to include(
        "Total volunteer hours requested until now: 2.5 hours",
        "Total volunteer hours approved until now: 0.0 hours",
        "Total volunteer hours rejected until now: 2.5 hours"
      )
    end

    it "lists each volunteer with hours once, not volunteers without hours or users outside the program" do
      make_hour(approval: true)
      make_hour(approval: false)
      make_hour(approval: nil)
      create(:user, :volunteer_with_volunteer_program)
      outsider = create(:user)
      create(:volunteer_hour, user: outsider, volunteer_task: task, approval: true)
      page = per_user_page
      expect(page.css("td.username").map { |cell| cell.text.squish }).to eq([owner.name.titleize])
      expect(page.css("td.username a").first["href"]).to eq(user_path(owner.username))
      expect(page.css("#query").first["placeholder"]).to eq("Find by: User")
    end

    it "shows each listed member's approved hours, 0.0 when they have none" do
      make_hour(approval: true, total_time: 2)
      make_hour(approval: true, total_time: 0.25)
      make_hour(approval: nil, total_time: 8)
      make_hour(user: other_volunteer, approval: false, total_time: 4)
      page = per_user_page
      rows = page.css("tr:has(td.username)")
      totals = rows.to_h { |row| [row.at_css("td.username").text.squish, row.at_css("td b").text.squish] }
      expect(totals).to eq(owner.name.titleize => "2.25", other_volunteer.name.titleize => "0.0")
    end

    it "shows 15 members on a page and the rest on the next" do
      members = create_list(:user, 16, :volunteer_with_volunteer_program)
      members.each { |member| make_hour(user: member, approval: true) }
      first = Nokogiri::HTML(get(volunteer_hour_per_user_volunteer_hours_path) && response.body)
      second = Nokogiri::HTML(get(volunteer_hour_per_user_volunteer_hours_path(page: 2)) && response.body)
      expect(first.css("td.username").size).to eq(15)
      expect(second.css("td.username").size).to eq(1)
    end

    it "lists every member once across the pages, ordered by name" do
      names = (1..17).map { |i| format("Member %02d", i) }
      names.reverse_each do |name|
        make_hour(user: create(:user, :volunteer_with_volunteer_program, name: name), approval: true)
      end
      shown = (1..2).flat_map do |page|
        get volunteer_hour_per_user_volunteer_hours_path(page: page)
        Nokogiri::HTML(response.body).css("td.username").map { |cell| cell.text.squish }
      end
      expect(shown).to eq(names)
    end
  end

  describe "volunteer_hour_per_user rows",
    mutant_expression: "VolunteerHoursController#volunteer_hour_per_user" do
    let(:other_task) { create(:volunteer_task, title: "front desk") }

    before do
      make_hour(approval: true, total_time: 2)
      create(:volunteer_hour, user: owner, volunteer_task: other_task, approval: false, total_time: 4)
      create(:volunteer_hour, user: owner, volunteer_task: other_task, approval: true, total_time: 1)
      make_hour(approval: nil, total_time: 7)
      vol_sign_in_as(:staff)
    end

    it "lists reviewed rows with task, hours and outcome, approved first, and no pending rows", :skip_bullet do
      get volunteer_hour_per_user_volunteer_hours_path
      page = Nokogiri::HTML(response.body)
      rows = page.css("th.volunteer_task").map { |th| th.parent.css("th").map { |c| c.text.squish } }
      expect(response).to have_http_status(:ok)
      expect(rows.map(&:first)).to match_array(["booth", "front desk", "front desk"])
      expect(rows.map(&:last)).to eq(["Approved", "Approved", "Not Approved"])
      expect(rows.flatten.join(" ")).not_to include("Pending")
      expect(page.css("td.username + td b").map { |b| b.text.strip }).to eq(["3.0"])
    end

    it "shows each member's approved total and reviewed rows, also for a member with no approved hours" do
      third = create(:user, :volunteer_with_volunteer_program)
      create(:volunteer_hour, user: other_volunteer, volunteer_task: other_task, approval: true, total_time: 5.5)
      create(:volunteer_hour, user: third, volunteer_task: task, approval: false, total_time: 6)
      create(:volunteer_hour, user: third, volunteer_task: task, approval: nil, total_time: 8)
      get volunteer_hour_per_user_volunteer_hours_path
      page = Nokogiri::HTML(response.body)
      members = page.css("td.username").to_h do |cell|
        main = cell.parent
        detail = main.next_element
        [cell.text.squish,
          {total: main.css("b").text.strip,
           rows: detail.css("th.volunteer_task").map { |th| th.parent.css("th").map { |c| c.text.squish } }}]
      end
      expect(members.keys).to match_array([owner, other_volunteer, third].map { |u| u.name.titleize })
      expect(members[owner.name.titleize][:total]).to eq("3.0")
      expect(members[other_volunteer.name.titleize])
        .to eq(total: "5.5", rows: [["front desk", "Time Worked: 5.5", "Approved"]])
      expect(members[third.name.titleize][:total]).to eq("0.0")
      expect(members[third.name.titleize][:rows].map(&:last)).to eq(["Not Approved"])
    end

    it "runs the same number of queries whatever the number of members on the page", :skip_bullet do
      page_queries = -> { count_queries { get volunteer_hour_per_user_volunteer_hours_path } }
      page_queries.call # warm caches
      before_count = page_queries.call
      3.times do
        member = create(:user, :volunteer_with_volunteer_program)
        create(:volunteer_hour, user: member, volunteer_task: other_task, approval: true, total_time: 2)
        create(:volunteer_hour, user: member, volunteer_task: task, approval: false, total_time: 1)
      end
      expect(page_queries.call).to eq(before_count)
    end

    it "loads each row's task without one query per row" do
      get volunteer_hour_per_user_volunteer_hours_path
      expect(response).to have_http_status(:ok)
    end
  end
end
