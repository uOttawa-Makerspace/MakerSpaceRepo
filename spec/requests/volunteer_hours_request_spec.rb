# frozen_string_literal: true

require "rails_helper"

# The one volunteer hours page left: the hours per volunteer, for staff. The volunteer area's gate
# (`volunteer_access`) runs first, then the staff gate.
RSpec.describe "Volunteer hours per user (HTTP contract)", type: :request, mutant_expression: "VolunteerHoursController*" do
  let(:task) { create(:volunteer_task, title: "booth") }
  let(:owner) { create(:user, :volunteer_with_volunteer_program) }
  let(:other_volunteer) { create(:user, :volunteer_with_volunteer_program) }

  def make_hour(user: owner, approval: nil, total_time: 3, **attributes)
    create(:volunteer_hour, user: user, volunteer_task: task, approval: approval, total_time: total_time, **attributes)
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

    it "shows zero approved hours and no member table when nobody has hours" do
      page = per_user_page
      expect(header_lines(page)).to eq(["Total number of Volunteers: 0", "Total volunteer hours approved until now: 0.0 hours"])
      expect(page.css("td.username")).to be_empty
      expect(page.css("#query")).to be_empty
    end

    it "shows the number of volunteers and the approved hours only, leaving pending and rejected ones out" do
      make_hour(approval: true, total_time: 2)
      make_hour(approval: true, total_time: 0.25)
      make_hour(user: other_volunteer, approval: false, total_time: 4)
      make_hour(user: other_volunteer, approval: nil, total_time: 8)
      create(:user, :volunteer_with_volunteer_program)
      expect(header_lines(per_user_page))
        .to eq(["Total number of Volunteers: 3", "Total volunteer hours approved until now: 2.25 hours"])
    end

    it "does not list a member whose only hours are pending, and leaves the row stored" do
      pending_only = make_hour(approval: nil, total_time: 8)
      page = per_user_page
      expect(page.css("td.username")).to be_empty
      expect(pending_only.reload).to have_attributes(approval: nil, total_time: 8)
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
      # Created out of name order in both directions, so the order the database returns unasked cannot pass.
      names.partition.with_index { |_name, i| i.odd? }.flatten.each do |name|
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
      rows = page.css("td.volunteer_task").map { |th| th.parent.css("td").map { |c| c.text.squish } }
      expect(response).to have_http_status(:ok)
      expect(rows.map(&:first)).to match_array(["booth", "front desk", "front desk"])
      expect(rows.map(&:last)).to eq(["Approved", "Approved", "Not Approved"])
      expect(rows.flatten.join(" ")).not_to include("Pending")
      expect(page.css("td.username + td b").map { |b| b.text.strip }).to eq(["3.0"])
    end

    it "shows the date of each row, the newest first among the approved ones, also after a row was changed" do
      VolunteerHour.where(user: owner).delete_all
      dates = %w[2026-03-05 2026-03-02 2026-03-09].map { |day| Time.zone.parse("#{day} 12:00") }
      hours = dates.map { |date| make_hour(approval: true, total_time: 2, date_of_task: date) }
      make_hour(approval: false, total_time: 2, date_of_task: dates.max + 1.day)
      hours.first.update!(total_time: 3)

      { en: ["Mar 09, 2026", "Mar 05, 2026", "Mar 02, 2026", "Mar 10, 2026"],
        fr: ["9 mars 2026", "5 mars 2026", "2 mars 2026", "10 mars 2026"] }.each do |locale, shown|
        get volunteer_hour_per_user_volunteer_hours_path(locale: locale)
        expect(Nokogiri::HTML(response.body).css("td.volunteer_task + td").map { |cell| cell.text.squish }).to eq(shown)
      end
    end

    it "shows each member's approved total and reviewed rows, also for a member with no approved hours" do
      third = create(:user, :volunteer_with_volunteer_program)
      create(:volunteer_hour, user: other_volunteer, volunteer_task: other_task, approval: true, total_time: 5.5,
                              date_of_task: Time.zone.parse("2026-03-02 12:00"))
      create(:volunteer_hour, user: third, volunteer_task: task, approval: false, total_time: 6)
      create(:volunteer_hour, user: third, volunteer_task: task, approval: nil, total_time: 8)
      get volunteer_hour_per_user_volunteer_hours_path
      page = Nokogiri::HTML(response.body)
      members = page.css("td.username").to_h do |cell|
        main = cell.parent
        detail = main.next_element
        [cell.text.squish,
          {total: main.css("b").text.strip,
           rows: detail.css("td.volunteer_task").map { |th| th.parent.css("td").map { |c| c.text.squish } }}]
      end
      expect(members.keys).to match_array([owner, other_volunteer, third].map { |u| u.name.titleize })
      expect(members[owner.name.titleize][:total]).to eq("3.0")
      expect(members[other_volunteer.name.titleize])
        .to eq(total: "5.5", rows: [["front desk", "Mar 02, 2026", "Time Worked: 5.5", "Approved"]])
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

  describe "searching the members by name", mutant_expression: "VolunteerHoursController*" do
    def member_named(name)
      create(:user, :volunteer_with_volunteer_program, name: name).tap { |user| make_hour(user: user, approval: true) }
    end

    def listed(params)
      get volunteer_hour_per_user_volunteer_hours_path(params)
      Nokogiri::HTML(response.body).css("td.username").map { |cell| cell.text.squish }
    end

    before { vol_sign_in_as(:staff) }

    it "finds a member who is on a later page, ignoring case and accents" do
      (1..15).each { |i| member_named(format("Ana %02d", i)) }
      member_named("Zoé Tremblay")

      expect(listed({})).not_to include("Zoé Tremblay")
      expect(listed({query: " zoe "})).to eq(["Zoé Tremblay"])
    end

    it "also finds by username, and takes % and _ as they are typed" do
      found = member_named("Sam Sample")
      member_named("Pat Other")

      expect(listed({query: found.username})).to eq(["Sam Sample"])
      expect(listed({query: "%"})).to be_empty
      expect(listed({query: "_"})).to be_empty
    end

    it "keeps the search text in the box and in the page links, and the totals cover everyone" do
      (1..16).each { |i| member_named(format("Ana %02d", i)) }
      member_named("Bob")

      expect(listed({query: "ana"}).size).to eq(15)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("#query")["value"]).to eq("ana")
      expect(page.css("a.page-link").filter_map { |a| a["href"] }).to all(include("query=ana"))
      expect(page.css("h5").last.text.squish).to include("#{VolunteerHour.approved_hours_total} hours")
      expect(listed({query: "ana", page: 2})).to eq(["Ana 16"])
    end

    it "says that nobody matches instead of showing an empty table, and keeps the box" do
      member_named("Sam Sample")

      expect(listed({query: "nobody <here>"})).to be_empty
      page = Nokogiri::HTML(response.body)
      expect(page.text.squish).to include('No member matches "nobody <here>".')
      expect(page.css("table")).to be_empty
      expect(page.at_css("#query")["value"]).to eq("nobody <here>")
    end

    it "lists everyone again when the box is sent empty, and takes a text that is not a string" do
      member_named("Sam Sample")

      expect(listed({query: ""})).to eq(["Sam Sample"])
      expect(listed({query: ["a", "b"]})).to be_empty
      expect(response).to have_http_status(:ok)
    end
  end

  describe "the link in the volunteer Lists menu" do
    def lists_menu
      Nokogiri::HTML(response.body).css("[aria-labelledby='volunteerListsDropdown'] a")
    end

    def hours_link
      lists_menu.find { |link| link["href"] == volunteer_hour_per_user_volunteer_hours_path }
    end

    %i[staff admin].each do |role|
      it "is there for #{role}, in English and French" do
        vol_sign_in_as(role)
        get my_stats_volunteers_path(locale: "en")
        expect(hours_link.text).to eq("Volunteer Hours")
        get my_stats_volunteers_path(locale: "fr")
        expect(hours_link.text).to eq("Heures de bénévolat")
      end
    end

    it "is not there for a volunteer who is not staff" do
      vol_sign_in_as(:volunteer)
      get my_stats_volunteers_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(volunteer_hour_per_user_volunteer_hours_path)
    end
  end
end
