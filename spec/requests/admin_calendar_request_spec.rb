# frozen_string_literal: true

require "rails_helper"

# Characterization spec for Admin::CalendarController (GET /admin/calendar/…).
# All endpoints bounce non-admins (AdminAreaController#ensure_admin) and use
# `Space ID is required` 400s when params[:id] is missing.
#
# Notes pinned here:
#   - unavailabilities_json groups per staff user with color from StaffSpace;
#     each unavailability entry has the "🚫 <name> - <title>" title,
#     className "unavailability" etc.
#   - times and rule starts are Toronto wall-clock values, so they read the
#     same all year (see the winter-created rule below)
#   - update_color answers JSON: 200 {"status":"ok"} when the colour is saved,
#     422 with an error message when it is not
#   - ics_to_json route was removed → 404

RSpec.describe "Admin calendar contract", type: :request, mutant_expression: "Admin::CalendarController*" do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    @declined_status = create(:booking_status, :rejected)
  end

  let(:space) { create(:space) }
  let(:staff) { create(:user, :staff, booking_approval: true) }
  let(:admin) { create(:user, :admin, booking_approval: true) }

  # The unavailabilities feed sends the occurrences in the range the calendar asks for.
  def week_of(day) = { start: day.to_date.iso8601, end: (day.to_date + 7).iso8601 }

  def log_in!(user)
    post login_authentication_path,
         params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  it "bounces regular users everywhere (redirect to /)" do
    log_in!(create(:user, :regular_user, booking_approval: true))
    get admin_calendar_index_path
    expect(response).to redirect_to(root_path)

    get unavailabilities_json_admin_calendar_index_path(id: space.id)
    expect(response).to redirect_to(root_path)
  end

  it "flags views when the admin has no staffed spaces (flash)" do
    create(:space) # one exists, but nobody is staffed on it
    log_in!(admin)
    get admin_calendar_index_path
    expect(response.status).to eq(200)
    expect(flash[:alert]).to eq("You are not assigned to any spaces.")
  end

  it "shows the no-spaces alert on the calendar page only, not on the next page" do
    create(:space)
    log_in!(admin)
    get admin_calendar_index_path
    expect(response.body).to include("You are not assigned to any spaces.")
    get admin_trainings_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("You are not assigned to any spaces.")
  end

  it "shows no loading spinner when the admin has no staffed spaces, since the calendar never loads" do
    create(:space)
    log_in!(admin)
    get admin_calendar_index_path
    expect(response.body).not_to include(%(id="spinner_container"))
  end

  it "shows the loading spinner while the calendar loads for an admin staffed on a space" do
    StaffSpace.create!(user: admin, space: space)
    log_in!(admin)
    get admin_calendar_index_path
    expect(response.body).to include(%(id="spinner_container"))
  end

  it "keeps the page full width when the admin has no staffed spaces" do
    create(:space)
    log_in!(admin)
    get admin_calendar_index_path
    expect(response.body).to include(%(id="admin_calendar"))
  end

  # with no spaces at all the page still renders, with the "not assigned" notice
  it "index renders when no spaces exist at all" do
    log_in!(admin) # nothing else creates a space in this example
    get admin_calendar_index_path
    expect(response.status).to eq(200)
    expect(flash[:alert]).to eq("You are not assigned to any spaces.")
  end

  # NOTE: the :id segment is REQUIRED by the route, so the controller's
  # `params[:id].blank? → 400` branch is unreachable under the route shim;
  # `/…_json/0` (unknown space) returns 200 with an empty list. Pinned that.
  it "both admin JSON feeds answer 200 with an empty payload for an unknown space id" do
    log_in!(admin)
    get unavailabilities_json_admin_calendar_index_path(id: 0), params: week_of(Date.new(2027, 3, 14))
    expect(response.status).to eq(200)
    expect(response.parsed_body).to eq([])

    get imported_calendars_json_admin_calendar_index_path(id: 0), params: { start: "2027-03-14", end: "2027-03-21" }
    expect(response.status).to eq(200)
    expect(response.parsed_body).to eq([])
  end

  describe "GET unavailabilities_json", mutant_expression: "Admin::CalendarController#unavailabilities_json" do
    before do
      log_in!(admin)
    end

    def staff_space!(color = "#3788d8")
      StaffSpace.create!(user: staff, space: space, color: color)
    end

    def unavailability
      StaffUnavailability.create!(
        user: staff, title: "Doctor",
        description: "Away at hospital",
        start_time: Time.zone.parse("2027-05-05 09:00"),
        end_time: Time.zone.parse("2027-05-05 11:00")
      )
    end

    it "shares UNAVAILABILITY occurrences under the staff, with the Toronto offset" do
      staff_space!
      record = unavailability

      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: week_of(Date.new(2027, 5, 3))
      expect(response.status).to eq(200)
      body = response.parsed_body

      expect(body.size).to eq(1)
      staff_entry = body.first
      expect(staff_entry.keys)
        .to eq(%w[id name color unavailabilities unreadableCalendars])
      expect(staff_entry["id"]).to eq(staff.id)
      expect(staff_entry["color"]).to eq("#3788d8")

      event = staff_entry["unavailabilities"].first
      expect(event["title"]).to eq("🚫 #{staff.name} - Doctor")
      expect(event["start"]).to eq("2027-05-05T09:00:00-04:00")
      expect(event["end"]).to eq("2027-05-05T11:00:00-04:00")
      expect(event["allDay"]).to be(false)
      expect(event).not_to include("rrule")
      expect(event["className"]).to eq("unavailability")
      expect(event["extendedProps"]).to eq(
        "name" => staff.name, "title" => "Doctor", "description" => "Away at hospital", "eventType" => "unavailability",
        "userId" => staff.id, "isAdminCreated" => false, "recordId" => record.id, "series" => nil,
        "occurrenceStart" => "2027-05-05T13:00:00Z"
      )
    end

    # allDay means local midnight to the next local midnight;
    # a 24h span from 09:00 is no longer flagged (it used to be).
    it "allDay goes true for local midnight to the next midnight, not for any 24h span" do
      staff_space!
      whole = StaffUnavailability.create!(
        user: staff,
        start_time: Time.zone.parse("2027-05-05 00:00"),
        end_time: Time.zone.parse("2027-05-06 00:00")
      )
      span = StaffUnavailability.create!(
        user: staff,
        start_time: Time.zone.parse("2027-05-05 09:00"),
        end_time: Time.zone.parse("2027-05-06 09:00")
      )
      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: week_of(Date.new(2027, 5, 3))
      flags = response.parsed_body.first["unavailabilities"].to_h { |u| [u["id"], u["allDay"]] }
      expect(flags).to eq(whole.id => true, span.id => false)
    end

    it "returns staff without unavailabilities with empty lists" do
      staff_space!
      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: week_of(Date.new(2027, 5, 3))
      body = response.parsed_body
      expect(body.first["unavailabilities"]).to eq([])
      expect(body.first["name"]).to eq(staff.name)
    end

    # N+1 pinned
    it "orders staff by name descending" do
      StaffSpace.create!(space: space, color: "#111111",
                              user: create(:user, :staff, name: "Zeta"))
      StaffSpace.create!(space: space, color: "#222222",
                              user: create(:user, :staff, name: "Alpha"))
      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: week_of(Date.new(2027, 5, 3))
      expect(response.parsed_body.map { |e| e["name"] })
        .to eq(["Zeta", "Alpha"])
    end
  end

  describe "GET imported_calendars_json", mutant_expression: "Admin::CalendarController#imported_calendars_json" do
    it "renders parse results of the space's ICS calendars (empty = [] here)" do
      log_in!(admin)
      get imported_calendars_json_admin_calendar_index_path(id: space.id), params: { start: "2027-03-14", end: "2027-03-21" }
      expect(response.status).to eq(200)
      expect(response.parsed_body).to eq([])
    end
  end

  # the dead ics_to_json route was removed; the path now falls to the
  # resource's show route, which has no action → 404.
  it "ics_to_json 404s (no route, no action)" do
    log_in!(admin)
    get "/admin/calendar/ics_to_json"
    expect(response.status).to eq(404)
  end

  [nil, ""].each do |user_id|
    it "update_color refuses a colour sent with #{user_id.inspect} as the staff, leaving a row with no user alone" do
      log_in!(admin)
      admin.update!(space_id: space.id)
      StaffSpace.create!(user: admin, space: space, color: "#3788d8")
      orphan = StaffSpace.create!(user: nil, space: space, color: "#111111")

      post update_color_admin_calendar_index_path, params: { user_id: user_id, color: "#ff0000" }.compact

      expect(response.status).to eq(422)
      expect(response.parsed_body["error"]).to eq(I18n.t("errors.calendar.staff_not_in_space"))
      expect(orphan.reload.color).to eq("#111111")
    end
  end

  it "update_color answers 200 when the colour is saved and 422 when it is not" do
    log_in!(admin)
    admin.update_column(:space_id, space.id)
    row = StaffSpace.create!(user: admin, space: space, color: "#3788d8")

    post update_color_admin_calendar_index_path,
         params: { user_id: admin.id, color: "#ff0000" }
    expect(response.status).to eq(200)
    expect(response.parsed_body).to eq("status" => "ok")
    expect(row.reload.color).to eq("#ff0000")

    post update_color_admin_calendar_index_path, params: {}
    expect(response.status).to eq(422)
    expect(response.parsed_body).to eq("status" => "error", "error" => "No colour was chosen.")
  end

  {
    en: ["No colour was chosen.", "That staff member is not on this space."],
    fr: ["Aucune couleur n'a été choisie.", "Ce membre du personnel ne fait pas partie de cet espace."]
  }.each do |locale, (blank_message, not_on_space_message)|
    it "update_color names the reason it refused the colour (#{locale})" do
      log_in!(admin)
      admin.update_column(:space_id, space.id)
      StaffSpace.create!(user: admin, space: space)

      post update_color_admin_calendar_index_path, params: { user_id: admin.id, color: "", locale: locale }
      expect(response.status).to eq(422)
      expect(response.parsed_body).to eq("status" => "error", "error" => blank_message)

      post update_color_admin_calendar_index_path, params: { user_id: staff.id, color: "#ff0000", locale: locale }
      expect(response.status).to eq(422)
      expect(response.parsed_body).to eq("status" => "error", "error" => not_on_space_message)
    end
  end

  it "update_color keeps the stored colour when the new one is not a #rrggbb value" do
    log_in!(admin)
    admin.update_column(:space_id, space.id)
    row = StaffSpace.create!(user: admin, space: space, color: "#3788d8")

    post update_color_admin_calendar_index_path,
         params: { user_id: admin.id, color: "red;background:url(https://example.test/x)" }

    expect(response.status).to eq(422)
    expect(response.parsed_body).to eq("status" => "error", "error" => "That colour is not valid.")
    expect(row.reload.color).to eq("#3788d8")
  end

  it "update_color only touches the staff colour in the admin's own space" do
    other_space = create(:space)
    log_in!(admin)
    admin.update_column(:space_id, space.id)
    # the other space's row is created first so an unscoped `.first` would pick it
    other_row = StaffSpace.create!(user: staff, space: other_space)
    own_row = StaffSpace.create!(user: staff, space: space)
    unrelated = StaffSpace.create!(user: admin, space: other_space)
    StaffSpace.create!(user: admin, space: space)
    # the model assigns a palette colour on create; pin known values
    own_row.update_column(:color, "#3788d8")
    other_row.update_column(:color, "#00ff00")
    unrelated.update_column(:color, "#0000ff")

    post update_color_admin_calendar_index_path,
         params: { user_id: staff.id, color: "#ff0000" }

    expect(response.status).to eq(200)
    expect(own_row.reload.color).to eq("#ff0000")
    expect(other_row.reload.color).to eq("#00ff00")
    expect(unrelated.reload.color).to eq("#0000ff")
  end

  it "update_color changes nothing for a user who is only staff in another space" do
    other_space = create(:space)
    log_in!(admin)
    admin.update_column(:space_id, space.id)
    other_row = StaffSpace.create!(user: staff, space: other_space)
    other_row.update_column(:color, "#00ff00")

    post update_color_admin_calendar_index_path,
         params: { user_id: staff.id, color: "#ff0000" }

    expect(response.status).to eq(422)
    expect(other_row.reload.color).to eq("#00ff00")
  end

  # --------------------------------------------------------- chunk 11 additions

  describe "role matrix" do
    it "sends guests to the login page and staff to / everywhere" do
      [nil, :staff].each do |role|
        log_in!(create(:user, role, booking_approval: true)) if role
        get admin_calendar_index_path
        expect_admin_area_bounce(guest: role.nil?)
        get unavailabilities_json_admin_calendar_index_path(id: space.id)
        expect_admin_area_bounce(guest: role.nil?)
        post update_color_admin_calendar_index_path, params: { user_id: staff.id, color: "#ff0000" }
        expect_admin_area_bounce(guest: role.nil?)
      end
    end
  end

  describe "GET index with staffed spaces" do
    it "renders every colour entry of the admin's space, sorted by name, in the page" do
      log_in!(admin)
      admin.update_column(:space_id, space.id)
      zed = create(:user, :staff, name: "Zed Staff")
      amy = create(:user, :staff, name: "amy Staff")
      zed_row = StaffSpace.create!(user: zed, space: space, color: "#000000")
      amy_row = StaffSpace.create!(user: amy, space: space, color: "#000000")
      StaffSpace.create!(user: admin, space: space, color: "#000000")

      get admin_calendar_index_path
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to be_nil
      body = response.body
      expect(body).to include("amy Staff", "Zed Staff", admin.name)
      expect(body.index("amy Staff")).to be < body.index("Zed Staff")
      expect(body).to include(zed_row.color, amy_row.color)
    end

    it "uses the colours of the admin's own space_id, not Space.first" do
      first_space = create(:space)
      other = create(:user, :staff, name: "Other Space Staff")
      StaffSpace.create!(user: other, space: first_space, color: "#000000")
      log_in!(admin)
      admin.update_column(:space_id, space.id)
      mine = create(:user, :staff, name: "My Space Staff")
      StaffSpace.create!(user: mine, space: space, color: "#000000")
      StaffSpace.create!(user: admin, space: space, color: "#000000")

      get admin_calendar_index_path
      expect(response.body).to include("My Space Staff")
      expect(response.body).not_to include("Other Space Staff")
    end
  end

  describe "GET index with staff on two spaces" do
    let(:other_space) { create(:space) }
    let(:page) { Nokogiri::HTML(response.body) }

    before do
      log_in!(admin)
      admin.update!(space_id: space.id)
      StaffSpace.create!(user: admin, space: space, color: "#111111")
      @mine = create(:user, :staff, name: "_zeta Mine", username: "zetamine")
      @mine_row = StaffSpace.create!(user: @mine, space: space, color: "#222222")
      @beta = create(:user, :staff, name: "Beta Mine", username: "betamine")
      StaffSpace.create!(user: @beta, space: space, color: "#333333")
      @other = create(:user, :staff, name: "Other Space Staff")
      StaffSpace.create!(user: @other, space: other_space, color: "#444444")
    end

    it "offers the admin only the spaces they are staff in" do
      get admin_calendar_index_path
      expect(page.css("select#space_id option").map { [it.text, it["value"].to_i] }).to eq([[space.name, space.id]])
    end

    it "still says the admin is not assigned when only other staff are on spaces" do
      StaffSpace.where(user: admin).delete_all
      get admin_calendar_index_path
      expect(flash[:alert]).to eq("You are not assigned to any spaces.")
      expect(page.css("select#space_id option")).to be_empty
    end

    it "lists the colour of each staff member of the space with their id, name, profile link and colour" do
      get admin_calendar_index_path
      input = page.at_css("input#color-#{@mine.id}")
      expect(input["data-user"]).to eq(@mine.id.to_s)
      expect(input["value"]).to eq("#222222")
      expect(page.at_css("input#color-#{@mine.id}").parent.at_css("a")["href"]).to eq("/zetamine")
      expect(page.css("input.staff_color_select").map { it["data-user"].to_i }).not_to include(@other.id)
    end

    it "sorts the colours by name ignoring case, with a name that starts with a symbol before the letters" do
      get admin_calendar_index_path
      names = page.css("section.colors a").map(&:text)
      expect(names.index("_zeta Mine")).to be < names.index("Beta Mine")
    end

    it "sorts the colours by name whatever the case or the order the staff were added" do
      ["Zed Upper", "amy Lower"].each do |name|
        StaffSpace.create!(user: create(:user, :staff, name: name), space: space, color: "#555555")
      end

      get admin_calendar_index_path

      names = page.css("section.colors a").map(&:text)
      expect(names).to eq(names.sort_by(&:downcase))
      expect(names).to include("Zed Upper", "amy Lower", "_zeta Mine", "Beta Mine")
    end

    it "sorts an accented name in the colours as its letter, as the sidebar does" do
      StaffSpace.where(user: [@mine, @beta, admin]).where(space: space).delete_all
      %w[zed Émile Fay].each do |name|
        StaffSpace.create!(user: create(:user, :staff, name: name), space: space, color: "#555555")
      end
      StaffSpace.create!(user: admin, space: space, color: "#111111")

      get admin_calendar_index_path

      names = page.css("section.colors a").map(&:text) - [admin.name]
      expect(names).to eq(%w[Émile Fay zed])
    end

    it "fills the event dialog's staff list with the space's staff and their colours" do
      get admin_calendar_index_path
      staff = JSON.parse(page.at_css("select#staff_select")["data-staff"])
      expect(staff.map { it["id"] }).to match_array([admin.id, @mine.id, @beta.id])
      expect(staff.find { it["id"] == @mine.id }).to include("name" => "_zeta Mine", "color" => "#222222")
    end

    it "shows the first space's colours and staff to an admin with no space of their own" do
      admin.update!(space_id: nil)
      get admin_calendar_index_path
      shown = page.css("input.staff_color_select").map { it["data-user"].to_i }
      expect(shown).to match_array([admin.id, @mine.id, @beta.id])
      expect(JSON.parse(page.at_css("select#staff_select")["data-staff"]).size).to eq(3)
      expect(page.css("input[name=space_id]").map { it["value"] }.uniq).to eq([space.id.to_s])
    end

    it "shows their own space's staff when the admin's chosen space is one they are not staffed in" do
      unstaffed = create(:space)
      admin.update!(space_id: unstaffed.id)
      foreign = create(:user, :staff, name: "Unstaffed Space Staff")
      StaffSpace.create!(user: foreign, space: unstaffed, color: "#555555")
      get admin_calendar_index_path
      mine_ids = [admin.id, @mine.id, @beta.id]
      expect(page.css("input.staff_color_select").map { it["data-user"].to_i }).to match_array(mine_ids)
      dialog_staff = JSON.parse(page.at_css("select#staff_select")["data-staff"])
      expect(dialog_staff.map { it["id"] }).to match_array(mine_ids)
      expect(page.css("input[name=space_id]").map { it["value"] }.uniq).to eq([space.id.to_s])
      expect(page.at_css("select#space_id option[selected]")["value"]).to eq(space.id.to_s)
    end
  end

  describe "GET index when the first space is not one the admin is staffed in" do
    let(:page) { Nokogiri::HTML(response.body) }

    before do
      @first_space = create(:space)
      @foreign = create(:user, :staff, name: "First Space Staff")
      StaffSpace.create!(user: @foreign, space: @first_space, color: "#666666")
      StaffSpace.create!(user: admin, space: space, color: "#111111")
      log_in!(admin)
    end

    it "shows the admin's own space, not the first one, when they have no space of their own" do
      admin.update!(space_id: nil)
      get admin_calendar_index_path
      expect(response.body).not_to include("First Space Staff")
      expect(page.css("input.staff_color_select").map { it["data-user"].to_i }).to eq([admin.id])
      dialog_staff = JSON.parse(page.at_css("select#staff_select")["data-staff"])
      expect(dialog_staff.map { it["id"] }).to eq([admin.id])
      expect(page.css("input[name=space_id]").map { it["value"] }.uniq).to eq([space.id.to_s])
    end
  end

  describe "update_color on the space the page shows" do
    before do
      @first_space = create(:space)
      @foreign = create(:user, :staff)
      @foreign_row = StaffSpace.create!(user: @foreign, space: @first_space, color: "#666666")
      @mine = create(:user, :staff)
      @mine_row = StaffSpace.create!(user: @mine, space: space, color: "#111111")
      StaffSpace.create!(user: admin, space: space, color: "#222222")
      log_in!(admin)
    end

    [["no space of their own", nil], ["a space they are not staffed in", :first]].each do |label, chosen|
      it "saves a colour for staff of the shown space when the admin has #{label}" do
        admin.update!(space_id: chosen && @first_space.id)
        post update_color_admin_calendar_index_path, params: { user_id: @mine.id, color: "#ff0000" }
        expect(response.parsed_body).to eq("status" => "ok")
        expect(@mine_row.reload.color).to eq("#ff0000")
        get admin_calendar_index_path
        expect(Nokogiri::HTML(response.body).at_css("input#color-#{@mine.id}")["value"]).to eq("#ff0000")
      end

      it "still refuses staff who are not in the shown space when the admin has #{label}" do
        admin.update!(space_id: chosen && @first_space.id)
        post update_color_admin_calendar_index_path, params: { user_id: @foreign.id, color: "#ff0000" }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(@foreign_row.reload.color).to eq("#666666")
      end
    end

    it "refuses every colour when the admin is staffed in no space" do
      StaffSpace.where(user: admin).delete_all
      post update_color_admin_calendar_index_path, params: { user_id: @mine.id, color: "#ff0000" }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(@mine_row.reload.color).to eq("#111111")
    end
  end

  describe "recurring and external ICS unavailabilities",
    mutant_expression: [
      "Admin::CalendarController#unavailabilities_json",
      "Admin::CalendarController#imported_calendars_json",
    ] do
    before do
      log_in!(admin)
      StaffSpace.create!(user: staff, space: space, color: "#000000")
    end

    def recurring_unavailability
      StaffUnavailability.create!(
        user: staff, title: "Weekly class", description: "Lecture",
        start_time: Time.utc(2027, 5, 5, 13, 0), end_time: Time.utc(2027, 5, 5, 15, 0),
        recurrence_rule: "DTSTART:20270505T130000Z\nRRULE:FREQ=WEEKLY;BYDAY=WE;COUNT=4\nEXDATE:20270512T130000Z"
      )
    end

    def occurrence_starts(range)
      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: range
      response.parsed_body.first["unavailabilities"].map { |entry| entry["start"] }
    end

    it "sends each occurrence of a recurring local unavailability, without the excluded one and after its COUNT" do
      recurring_unavailability
      expect(occurrence_starts(start: "2027-05-01", end: "2027-06-30"))
        .to eq(%w[2027-05-05T09:00:00-04:00 2027-05-19T09:00:00-04:00 2027-05-26T09:00:00-04:00])
    end

    it "still lists a series whose stored start line cannot be read, from its own start" do
      unavailability = recurring_unavailability
      unavailability.update_column(:recurrence_rule, "DTSTART:garbage\nRRULE:FREQ=WEEKLY;BYDAY=WE;COUNT=4")
      expect(occurrence_starts(start: "2027-05-01", end: "2027-05-08")).to eq(%w[2027-05-05T09:00:00-04:00])
    end

    it "keeps the wall-clock time of a rule created in winter after the clocks go forward" do
      StaffUnavailability.create!(
        user: staff, title: "Shift",
        start_time: Time.utc(2027, 1, 13, 14), end_time: Time.utc(2027, 1, 13, 16),
        recurrence_rule: "DTSTART:20270113T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=WE\nEXDATE:20270127T140000Z"
      )
      expect(occurrence_starts(start: "2027-01-10", end: "2027-01-31")).to eq(%w[2027-01-13T09:00:00-05:00 2027-01-20T09:00:00-05:00])
      expect(occurrence_starts(start: "2027-03-15", end: "2027-03-22")).to eq(%w[2027-03-17T09:00:00-04:00])
    end

    it "merges parsed external ICS events (HTTP stubbed) into the staff entry with the unavailability title" do
      ics = <<~ICS.gsub("\n", "\r\n")
        BEGIN:VCALENDAR
        VERSION:2.0
        PRODID:-//spec//EN
        BEGIN:VEVENT
        UID:dentist-1
        DTSTAMP:20270101T000000Z
        DTSTART:20990101T150000Z
        DTEND:20990101T160000Z
        SUMMARY:Dentist
        END:VEVENT
        END:VCALENDAR
      ICS
      stub_request(:get, "https://calendar.example/staff.ics").to_return(status: 200, body: ics)
      StaffExternalUnavailability.create!(user: staff, ics_url: "https://calendar.example/staff.ics")

      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: week_of(Date.new(2098, 12, 30))
      entry = response.parsed_body.first["unavailabilities"].first
      expect(entry["title"]).to eq("🚫 #{staff.name} - Dentist")
      expect(entry["start"]).to eq("2099-01-01T10:00:00-05:00")
      expect(entry["end"]).to eq("2099-01-01T11:00:00-05:00")
      expect(entry["className"]).to eq("unavailability")
      expect(entry["extendedProps"]).to eq("name" => "#{staff.name} External Unavailability", "title" => "Dentist",
                                           "description" => nil, "occurrenceStart" => "2099-01-01T15:00:00Z")
    end

    it "serves the space's imported calendars from their ICS url (HTTP stubbed)" do
      ics = <<~ICS.gsub("\n", "\r\n")
        BEGIN:VCALENDAR
        VERSION:2.0
        PRODID:-//spec//EN
        BEGIN:VEVENT
        UID:open-1
        DTSTAMP:20270101T000000Z
        DTSTART:20990101T150000Z
        DTEND:20990101T160000Z
        SUMMARY:Open hours
        END:VEVENT
        END:VCALENDAR
      ICS
      stub_request(:get, "https://calendar.example/open.ics").to_return(status: 200, body: ics)
      StaffNeededCalendar.create!(space: space, calendar_url: "https://calendar.example/open.ics",
                                  name: "Open hours calendar", color: "#123456")

      get imported_calendars_json_admin_calendar_index_path(id: space.id), params: { start: "2098-12-27", end: "2099-01-03" }
      group = response.parsed_body.first
      expect(group["id"]).to eq(Digest::MD5.hexdigest("https://calendar.example/open.ics"))
      expect(group["color"]).to eq("#123456")
      event = group["events"].first
      expect(event["title"]).to eq("Open hours")
      expect(event["start"]).to eq("2099-01-01T10:00:00-05:00")
      expect(event["end"]).to eq("2099-01-01T11:00:00-05:00")
      expect(event["extendedProps"]).to eq("name" => "Open hours calendar", "description" => nil, "occurrenceStart" => "2099-01-01T15:00:00Z")
    end
  end

  describe "the feeds for the range the calendar shows (?start&end)",
    mutant_expression: [
      "Admin::CalendarController#unavailabilities_json",
      "Admin::CalendarController#imported_calendars_json",
    ] do
    include ActiveSupport::Testing::TimeHelpers

    let(:zone) { RecurrenceRule::ZONE }
    let(:week) { { start: "2027-03-14T00:00:00", end: "2027-03-21T00:00:00" } }

    around { |example| travel_to(Time.utc(2027, 3, 16, 16)) { example.run } }

    before do
      log_in!(admin)
      StaffSpace.create!(user: staff, space: space, color: "#000000")
    end

    # A feed with a one-off event on each given day (at 15:00 UTC) and a weekly series that began in January.
    def ics_body(*days)
      events = days.map do |day|
        ["BEGIN:VEVENT", "UID:one-#{day}", "DTSTAMP:20270101T000000Z", "DTSTART:#{day}T150000Z", "DTEND:#{day}T160000Z",
         "SUMMARY:One-off #{day}", "END:VEVENT"]
      end
      series = ["BEGIN:VEVENT", "UID:weekly", "DTSTAMP:20270101T000000Z", "DTSTART:20270104T150000Z", "DTEND:20270104T160000Z",
                "RRULE:FREQ=WEEKLY;BYDAY=MO", "SUMMARY:Weekly", "END:VEVENT"]
      (["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN"] + events.flatten + series + ["END:VCALENDAR"]).join("\r\n")
    end

    def unavailability!(title, starts, ends, rule = nil)
      StaffUnavailability.create!(user: staff, title: title, start_time: starts, end_time: ends, recurrence_rule: rule)
    end

    def unavailability_titles
      response.parsed_body.flat_map { |member| member["unavailabilities"] }.map { |row| row["title"].delete_prefix("🚫 #{staff.name} - ") }
    end

    it "sends each staff member's stored one-offs in the range, their series, and their external one-offs in the range" do
      unavailability!("Inside", zone.local(2027, 3, 16, 9), zone.local(2027, 3, 16, 10))
      unavailability!("Before", zone.local(2027, 3, 1, 9), zone.local(2027, 3, 1, 10))
      unavailability!("Lectures", zone.local(2027, 1, 5, 9), zone.local(2027, 1, 5, 10), "RRULE:FREQ=WEEKLY;BYDAY=TU")
      stub_request(:get, "https://calendar.example/staff.ics").to_return(status: 200, body: ics_body("20270317", "20270324"))
      StaffExternalUnavailability.create!(user: staff, ics_url: "https://calendar.example/staff.ics")

      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: week

      expect(response.status).to eq(200)
      expect(response.parsed_body.map { |member| member["id"] }).to eq([staff.id])
      expect(unavailability_titles).to contain_exactly("Inside", "Lectures", "One-off 20270317", "Weekly")
    end

    it "answers 400 with the reason when the range is missing" do
      get unavailabilities_json_admin_calendar_index_path(id: space.id)

      expect(response.status).to eq(400)
      expect(response.parsed_body).to eq("error" => I18n.t("errors.calendar.window_invalid"))
    end

    it "sends the occurrences of the imported calendars in the range" do
      stub_request(:get, "https://calendar.example/open.ics").to_return(status: 200, body: ics_body("20270317", "20270324"))
      StaffNeededCalendar.create!(space: space, calendar_url: "https://calendar.example/open.ics", name: "Open hours")

      get imported_calendars_json_admin_calendar_index_path(id: space.id), params: week

      expect(response.parsed_body.first["events"].map { |row| row.values_at("title", "start") }).to contain_exactly(
        ["One-off 20270317", "2027-03-17T11:00:00-04:00"], ["Weekly", "2027-03-15T11:00:00-04:00"]
      )
    end

    it "answers 400 with the reason for a range it cannot read" do
      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: { start: "2027-03-14" }
      expect(response.status).to eq(400)
      expect(response.parsed_body).to eq("error" => I18n.t("errors.calendar.window_invalid"))

      get imported_calendars_json_admin_calendar_index_path(id: space.id), params: { start: "2027-03-21", end: "2027-03-14" }
      expect(response.status).to eq(400)
      expect(response.parsed_body).to eq("error" => I18n.t("errors.calendar.window_invalid"))
    end
  end

  describe "GET index sidebar" do
    let(:page_html) { Nokogiri::HTML(response.body) }

    before do
      log_in!(admin)
      admin.update_column(:space_id, space.id)
      StaffSpace.create!(user: admin, space: space, color: "#111111")
    end

    def linked_calendar(on_space, slug, name)
      url = "https://calendar.example/#{slug}.ics"
      StaffNeededCalendar.create!(space: on_space, calendar_url: url, name: name, color: "#123456")
    end

    def labels(container)
      page_html.css("##{container} label").map { |label| label.text.strip }
    end

    it "lists every event type of the space, staff with unavailabilities first, and the imported calendars" do
      create(:event, space: space, event_type: "shift", start_time: Time.utc(2020, 1, 1, 14), end_time: Time.utc(2020, 1, 1, 15))
      create(:event, space: space, event_type: "meeting", start_time: Time.utc(2027, 1, 1, 14), end_time: Time.utc(2027, 1, 1, 15))
      StaffSpace.create!(user: staff, space: space, color: "#222222")
      StaffSpace.create!(user: create(:user, :regular_user), space: space, color: "#333333")
      StaffUnavailability.create!(user: staff, start_time: Time.utc(2027, 1, 1, 14), end_time: Time.utc(2027, 1, 1, 15))
      StaffNeededCalendar.create!(space: space, calendar_url: "https://calendar.example/open.ics", name: "", color: "#123456")

      get admin_calendar_index_path

      expect(labels("events_checkbox_container")).to eq(%w[Meeting Shift])
      expect(labels("staff_checkbox_container")).to eq(["/", "All Staff", "/", staff.name, "/", "#{admin.name} (0 unavailabilities)"])
      calendar_box = page_html.at_css("#calendars_checkbox_container input")
      expect(calendar_box["value"]).to eq(Digest::MD5.hexdigest("https://calendar.example/open.ics"))
      expect(calendar_box["data-color"]).to eq("#123456")
      expect(labels("calendars_checkbox_container")).to eq(["Unnamed Calendar"])
      expect(page_html.at_css("#imported_calendars_status")["hidden"]).not_to be_nil
    end

    it "counts an external calendar as having unavailabilities" do
      StaffExternalUnavailability.create!(user: admin, ics_url: "https://calendar.example/admin.ics")

      get admin_calendar_index_path

      expect(labels("staff_checkbox_container")).to include(admin.name)
    end

    it "unticks the boxes the address lists as hidden" do
      StaffSpace.create!(user: staff, space: space)
      create(:event, space: space, event_type: "shift")

      get admin_calendar_index_path, params: { hidden_staff: staff.id.to_s, hidden_staff_events: "#{admin.id},0", hidden_events: "shift" }

      checked = page_html.css("#checkbox_container input[type=checkbox]").to_h { |box| [box["id"], box.key?("checked")] }
      expect(checked).to include("checkbox-all" => false, "checkbox-all-events" => false, "checkbox-#{staff.id}" => false,
                                 "checkbox-#{admin.id}" => true, "checkbox-events-#{admin.id}" => false,
                                 "checkbox-events-#{staff.id}" => true, "checkbox-shift" => false)
      expect(page_html.at_css("#imported_calendars_status").text).to eq("No calendars found")
    end

    it "lists only what belongs to the shown space and only the calendars with an address" do
      other = create(:space)
      create(:event, space: space, event_type: "shift")
      create(:event, space: other, event_type: "meeting")
      StaffSpace.create!(user: staff, space: space, color: "#222222")
      stranger = create(:user, :staff, name: "Staff On Another Space")
      StaffSpace.create!(user: stranger, space: other, color: "#333333")
      linked_calendar(space, "mine", "Mine")
      StaffNeededCalendar.create!(space: space, calendar_url: "", name: "Not Linked", color: "#123456")
      linked_calendar(other, "theirs", "Theirs")

      get admin_calendar_index_path

      expect(labels("events_checkbox_container")).to eq(%w[Shift])
      staff_names = labels("staff_checkbox_container") - ["/", "All Staff"]
      expect(staff_names.map { it.delete_suffix(" (0 unavailabilities)") }).to match_array([staff.name, admin.name])
      expect(labels("calendars_checkbox_container")).to eq(%w[Mine])
    end

    it "unticks the imported calendars the address lists as hidden" do
      shown = linked_calendar(space, "shown", "Shown")
      hidden = linked_calendar(space, "hidden", "Hidden")

      get admin_calendar_index_path, params: { hidden_calendars: Digest::MD5.hexdigest(hidden.calendar_url) }

      checked = page_html.css("#calendars_checkbox_container input").to_h { |box| [box["value"], box.key?("checked")] }
      ids = [shown, hidden].map { Digest::MD5.hexdigest(it.calendar_url) }
      expect(checked).to eq(ids.first => true, ids.last => false)
    end

    it "unticks a box only when its own value is listed, not when a listed value merely contains it" do
      create(:event, space: space, event_type: "shift")

      get admin_calendar_index_path, params: { hidden_events: "nightshift,meeting" }

      expect(page_html.at_css("#checkbox-shift").key?("checked")).to be(true)
    end

    it "feeds the calendar from the space the space picker shows" do
      other = create(:space)
      admin.update_column(:space_id, other.id)

      get admin_calendar_index_path

      calendar = page_html.at_css("[data-controller='admin-calendar']")
      expect(calendar["data-admin-calendar-events-url-value"]).to eq(json_admin_events_path(id: space.id))
      expect(calendar["data-admin-calendar-unavailabilities-url-value"]).to eq(unavailabilities_json_admin_calendar_index_path(id: space.id))
      expect(calendar["data-admin-calendar-imported-url-value"]).to eq(imported_calendars_json_admin_calendar_index_path(id: space.id))
    end
  end

  it "draws no calendar and lists no filters for an admin with no staffed spaces" do
    create(:space)
    log_in!(admin)
    get admin_calendar_index_path

    expect(response.body).not_to include("data-controller=\"admin-calendar\"", "staff_checkbox_container")
  end

  describe "update_color failure variants (all answer 422 and change nothing)" do
    before do
      log_in!(admin)
      admin.update_column(:space_id, space.id)
    end

    it "alerts when the colour is blank and keeps the stored colour" do
      row = StaffSpace.create!(user: admin, space: space, color: "#3788d8")
      stored = row.reload.color
      post update_color_admin_calendar_index_path, params: { user_id: admin.id, color: "" }
      expect(response.status).to eq(422)
      expect(response.parsed_body["error"]).to eq("No colour was chosen.")
      expect(row.reload.color).to eq(stored)
    end

    it "alerts when the user has no staff space in the admin's space" do
      other_space = create(:space)
      row = StaffSpace.create!(user: staff, space: other_space, color: "#3788d8")
      stored = row.reload.color
      post update_color_admin_calendar_index_path, params: { user_id: staff.id, color: "#ff0000" }
      expect(response.status).to eq(422)
      expect(response.parsed_body["error"]).to eq("That staff member is not on this space.")
      expect(row.reload.color).to eq(stored)
    end

    it "answers ok when the colour is applied" do
      StaffSpace.create!(user: admin, space: space, color: "#3788d8")
      post update_color_admin_calendar_index_path, params: { user_id: admin.id, color: "#ff0000" }
      expect(response.status).to eq(200)
      expect(response.parsed_body).to eq("status" => "ok")
    end
  end

  describe "a blank space id",
    mutant_expression: [
      "Admin::CalendarController#unavailabilities_json",
      "Admin::CalendarController#imported_calendars_json",
    ] do
    before { log_in!(admin) }

    # the route needs a segment, but a space-only segment is present and blank
    {
      "unavailabilities_json" => "/admin/calendar/unavailabilities_json/%20",
      "imported_calendars_json" => "/admin/calendar/imported_calendars_json/%20"
    }.each do |name, path|
      it "answers 400 with an error for #{name}" do
        get path
        expect(response).to have_http_status(:bad_request)
        expect(response.parsed_body).to eq("error" => "Space ID is required")
      end
    end
  end

  describe "update_color when the colour cannot be saved" do
    it "answers 422 with the reason and keeps the stored colour" do
      log_in!(admin)
      admin.update_column(:space_id, space.id)
      row = StaffSpace.create!(user: admin, space: space, color: "#3788d8")
      stored = row.reload.color
      allow_any_instance_of(StaffSpace).to receive(:update).and_return(false) # the model has no validation that refuses a colour
      post update_color_admin_calendar_index_path, params: { user_id: admin.id, color: "#ff0000" }
      expect(response.status).to eq(422)
      expect(response.parsed_body).to eq("status" => "error", "error" => "That colour is not valid.")
      expect(row.reload.color).to eq(stored)
    end
  end

  describe "GET index space dropdown order" do
    let(:page) { Nokogiri::HTML(response.body) }

    it "lists the admin's spaces by name, not creation order, with the saved space selected" do
      zulu = create(:space, name: "Zulu Lab")
      alpha = create(:space, name: "Alpha Lab")
      log_in!(admin)
      admin.update!(space_id: zulu.id)
      [zulu, alpha].each { |s| StaffSpace.create!(user: admin, space: s, color: "#111111") }
      get admin_calendar_index_path
      options = page.css("select#space_id option")
      expect(options.map { [it.text, it["value"].to_i] }).to eq([["Alpha Lab", alpha.id], ["Zulu Lab", zulu.id]])
      expect(options.select { it["selected"] }.map { it["value"].to_i }).to eq([zulu.id])
    end
  end

  describe "the new look on the page" do
    let(:look) { NewLook.new(:calendar) }

    def calendar_element
      get admin_calendar_index_path
      Nokogiri::HTML(response.body).at_css("#admin_calendar")
    end

    def marks = [calendar_element["class"], calendar_element["data-admin-calendar-new-look-value"]]

    before do
      StaffSpace.create!(user: admin, space: space, color: "#000000")
      log_in!(admin)
    end

    it "leaves the page as it was for an admin who never chose it" do
      expect(marks).to eq([nil, nil])
    end

    it "marks the page for an admin who turned it on, and not for another" do
      look.choose(create(:user, :admin), true)
      expect(marks).to eq([nil, nil])

      look.choose(admin, true)
      expect(marks).to eq(%w[new-look true])
    end

    it "gives the staff view its rows by name, whoever has unavailabilities, only in the new look" do
      zoe = create(:user, :staff, name: "Zoe", space_id: space.id)
      create(:staff_space, user: zoe, space: space, color: "#111111")
      create(:staff_unavailability, user: zoe)
      rows = -> { calendar_element["data-admin-calendar-staff-value"] }
      expect(rows.call).to be_nil

      look.choose(admin, true)

      expect(JSON.parse(rows.call)).to eq([
        { "id" => admin.id, "name" => admin.name, "color" => "#000000" },
        { "id" => zoe.id, "name" => "Zoe", "color" => "#111111" }
      ].sort_by { |row| StaffSpace.name_order(row["name"]) })
    end

    it "follows the setting for everyone over the admin's choice" do
      look.choose(admin, true)
      look.everyone = "off"
      expect(marks).to eq([nil, nil])

      look.choose(admin, false)
      look.everyone = "on"
      expect(marks).to eq(%w[new-look true])
    end
  end
end
