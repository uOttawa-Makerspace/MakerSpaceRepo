# frozen_string_literal: true

require "rails_helper"

# Chunk 13: VolunteersController (+ shadowing shifts).
#   index                       open to everyone (guests too)
#   join_volunteer_program      signed in
#   transcript                  inline sign-in check; own transcript, or any user for staff
#   my_stats, calendar, shadowing_shifts
#                               volunteer-program member, staff or admin (`grant_access`)
#   emails, populate_users, volunteer_list, new_event, create_event, delete_event
#                               staff/admin only (`ensure_staff`)
# Google Calendar is never reached: ShadowingHour.create_event/delete_event are stubbed (creation runs in a queued job).
RSpec.describe "Volunteers (HTTP contract)", type: :request, mutant_expression: "VolunteersController*" do
  HUBSPOT_URL = "https://5oe8xl.share-na3.hsforms.com/20slW0brbQJCsdeEck-8vuQ"

  def ivar(name)
    controller.instance_variable_get(name)
  end

  describe "GET /volunteers (index)", mutant_expression: "VolunteersController#index" do
    %i[guest regular role_only volunteer staff admin].each do |role|
      it "#{role}: renders" do
        vol_sign_in_as(role)
        get volunteers_path
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe "join buttons", mutant_expression: "VolunteersController#index" do
    # The action redirects cross-origin to HubSpot; a Turbo-fetched form would fail CORS, so Turbo is off for it.
    it "submits the join forms as plain (non-Turbo) POSTs" do
      vol_sign_in_as(:regular)
      get volunteers_path
      forms = Nokogiri::HTML5(response.body).css(%(form[action="#{join_volunteer_program_volunteers_path}"]))
      expect(forms.size).to eq(2)
      forms.each do |f|
        expect(f["method"]).to eq("post")
        expect(f["data-turbo"]).to eq("false")
      end
    end
  end

  describe "volunteer-area gate (grant_access)",
    mutant_expression: [
      "VolunteersController#my_stats",
      "VolunteersController#calendar",
      "VolunteersController#shadowing_shifts",
      "VolunteerAreaAccess#deny_volunteer_area",
    ] do
    { my_stats: :my_stats_volunteers_path, calendar: :calendar_volunteers_path,
      shadowing_shifts: :shadowing_shifts_volunteers_path }.each do |action, helper|
      it "guest: #{action} redirects to login" do
        get send(helper)
        expect(response).to redirect_to(login_path(back_to: send(helper)))
      end

      %i[regular role_only].each do |role|
        it "#{role}: #{action} redirects to root with an alert" do
          vol_sign_in_as(role)
          get send(helper)
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to eq("You cannot access this area.")
        end
      end

      %i[volunteer inactive staff admin].each do |role|
        it "#{role}: #{action} renders" do
          vol_sign_in_as(role)
          get send(helper)
          expect(response).to have_http_status(:ok)
        end
      end
    end
  end

  describe "staff-only gate (ensure_staff)",
    mutant_expression: [
      "VolunteersController#emails",
      "VolunteersController#volunteer_list",
      "VolunteersController#new_event",
    ] do
    { emails: :emails_volunteers_path, populate_users: :populate_users_volunteers_path, volunteer_list: :volunteer_list_volunteers_path, new_event: :new_event_volunteers_path,
      create_event: :create_event_volunteers_path, delete_event: :delete_event_volunteers_path }.each do |action, helper|
      it "guest: #{action} redirects to login" do
        verb = { create_event: :post, delete_event: :delete }.fetch(action, :get)
        send(verb, send(helper))
        expect(response.location).to include("/login")
      end

      # Users outside the volunteer program are refused by the volunteer area first, with its message; volunteers
      # by the staff gate, with the no-access message.
      area_alert = "You cannot access this area."
      staff_alert = "You don't have access to that page."
      alerts = { regular: area_alert, role_only: area_alert, volunteer: staff_alert, inactive: staff_alert }
      alerts.each do |role, alert|
        it "#{role}: #{action} redirects to root with an alert" do
          vol_sign_in_as(role)
          send({ create_event: :post, delete_event: :delete }.fetch(action, :get), send(helper))
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to eq(alert)
        end
      end
    end

    %i[staff admin].each do |role|
      it "#{role}: emails, volunteer_list and new_event render" do
        vol_sign_in_as(role)
        get emails_volunteers_path
        expect(response).to have_http_status(:ok)
        get volunteer_list_volunteers_path
        expect(response).to have_http_status(:ok)
        get new_event_volunteers_path
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe "GET /volunteers/volunteer_list", mutant_expression: "VolunteersController#volunteer_list" do
    it "splits volunteers by the program's active flag, ordered by name" do
      active_b = create(:user, :volunteer_with_volunteer_program, name: "Bea")
      active_a = create(:user, :volunteer_with_volunteer_program, name: "Abe")
      inactive = create(:user, :unactive_volunteer_with_volunteer_program, name: "Zed")
      create(:user, :regular_user)
      vol_login!(create(:user, :staff))
      get volunteer_list_volunteers_path
      expect(ivar(:@active_volunteers)).to eq([active_a, active_b])
      expect(ivar(:@unactive_volunteers)).to eq([inactive])
    end
  end

  describe "GET /volunteers/volunteer_list active tasks", mutant_expression: "VolunteersController#volunteer_list" do
    it "shows the title of a task an active volunteer has joined" do
      volunteer = create(:user, :volunteer_with_volunteer_program, name: "Abe")
      create(:volunteer_task_join, :active, volunteer_task: create(:volunteer_task, title: "Current chore"), user: volunteer)
      vol_login!(create(:user, :staff))

      get volunteer_list_volunteers_path

      expect(response).to have_http_status(:ok)
      expect(response.body.scan("Current chore").size).to eq(1)
    end
  end

  describe "GET /volunteers/volunteer_list previous tasks", mutant_expression: "VolunteersController#volunteer_list" do
    it "lists each task once, however many times the volunteer joined and left it" do
      volunteer = create(:user, :unactive_volunteer_with_volunteer_program, name: "Abe")
      task = create(:volunteer_task, title: "Repeat chore")
      create(:volunteer_task_join, :left, volunteer_task: task, user: volunteer)
      create(:volunteer_task_join, :not_active, volunteer_task: task, user: volunteer)
      create(:volunteer_task_join, :completed, volunteer_task: create(:volunteer_task, title: "One-off chore"), user: volunteer)
      vol_login!(create(:user, :staff))

      get volunteer_list_volunteers_path

      expect(response.body.scan(%(href="#{volunteer_task_path(task.id)}")).size).to eq(1)
      expect(response.body.scan("One-off chore").size).to eq(1)
    end
  end

  describe "GET /volunteers/volunteer_list directory", mutant_expression: "VolunteersController#volunteer_list" do
    def volunteer_named(name, factory)
      join = factory == :volunteer_with_volunteer_program ? :active : :completed
      create(:user, factory, name: name).tap do |volunteer|
        task = create(:volunteer_task, title: "Chore of #{name}")
        create(:volunteer_task_join, join, volunteer_task: task, user: volunteer)
        training = create(:training, name_en: "Session of #{name}")
        session = create(:training_session, training: training)
        Certification.create!(user: volunteer, level: "Beginner", training_session: session)
        project_cert = Certification.create!(user: volunteer, level: "Beginner")
        project = create(:proficient_project, training: create(:training, name_en: "Project of #{name}"))
        create(:proficient_project_session, certification: project_cert, user: volunteer, proficient_project: project)
      end
    end

    def listed(tab)
      Nokogiri::HTML5(response.body).css("##{tab} tbody tr").map do |row|
        [row.at_css("a[href^='/'][class*='fw-bold']").text.strip, row.text.squish]
      end
    end

    it "lists each tab's volunteers by name with their tasks and certifications, and no one outside the program" do
      names = { "Dora" => :volunteer_with_volunteer_program, "amy" => :volunteer_with_volunteer_program,
                "Ben" => :unactive_volunteer_with_volunteer_program,
                "anna" => :unactive_volunteer_with_volunteer_program }
      names.each { |name, factory| volunteer_named(name, factory) }
      other = create(:user, :regular_user, name: "Aaron Other")
      create(:program, :development_program, user: other, active: true)
      create(:program, :teams_program, user: create(:user, :regular_user, name: "Abel Other"), active: false)
      vol_login!(create(:user, :staff))

      get volunteer_list_volunteers_path

      active = listed("active-volunteers")
      inactive = listed("inactive-volunteers")
      expect(active.map(&:first)).to eq(%w[Amy Dora])
      expect(inactive.map(&:first)).to eq(%w[Anna Ben])
      (active + inactive).each do |name, text|
        label = names.keys.find { |given| given.casecmp?(name) }
        expect(text).to include("Session of #{label}", "Project of #{label}", "Chore of #{label}")
      end
      expect(response.body).not_to include("Aaron Other")
      expect(response.body).not_to include("Abel Other")
    end
  end

  describe "GET /volunteers/emails", mutant_expression: "VolunteersController#emails" do
    it "lists volunteer emails: all, active and inactive" do
      a = create(:user, :volunteer_with_volunteer_program)
      i = create(:user, :unactive_volunteer_with_volunteer_program)
      r = create(:user, :regular_user)
      vol_login!(create(:user, :staff))
      get emails_volunteers_path
      expect(ivar(:@all_emails)).to contain_exactly(a.email, i.email)
      expect(ivar(:@active_emails)).to eq([a.email])
      expect(ivar(:@unactive_emails)).to eq([i.email])
      expect(response.body).to include(i.email)
      expect(response.body).not_to include(r.email)
    end

    # emails is staff/admin only (ensure_staff), so self-enrolment does not expose it
    it "stays closed to a regular user who self-enrols through join_volunteer_program, and to volunteers" do
      create(:user, :volunteer_with_volunteer_program)
      user = create(:user, :regular_user)
      vol_login!(user)
      post join_volunteer_program_volunteers_path
      get emails_volunteers_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
    end
  end

  describe "GET /volunteers/populate_users", mutant_expression: "VolunteersController#populate_users" do
    it "returns volunteers as JSON, filtered case-insensitively by name" do
      match = create(:user, :volunteer_with_volunteer_program, name: "Marta Query")
      create(:user, :volunteer_with_volunteer_program, name: "Someone Else")
      create(:user, :regular_user, name: "Marta Regular")
      vol_login!(create(:user, :staff))
      get populate_users_volunteers_path(search: "mARTA")
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/json")
      body = JSON.parse(response.body)
      expect(body.keys).to eq(["users"])
      expect(body["users"].map { |u| u["id"] }).to eq([match.id])
    end

    it "returns only the id, name and username of each match" do
      target = create(:user, :volunteer_with_volunteer_program, name: "Target Person")
      vol_login!(create(:user, :staff))
      get populate_users_volunteers_path(search: "target")
      row = JSON.parse(response.body)["users"].first
      expect(row).to eq("id" => target.id, "name" => "Target Person", "username" => target.username)
    end

    it "is staff-only: a plain volunteer is sent away without a listing" do
      create(:user, :volunteer_with_volunteer_program, name: "Target Person")
      vol_login!(create(:user, :volunteer_with_volunteer_program))
      get populate_users_volunteers_path(search: "target")
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
    end

    it "returns nothing for a blank or too-short search" do
      create(:user, :volunteer_with_volunteer_program, name: "Marta Query")
      vol_login!(create(:user, :staff))
      ["", "m", "%", "__"].each do |term|
        get populate_users_volunteers_path(search: term)
        expect(JSON.parse(response.body)["users"]).to eq([]), term.inspect
      end
    end

    it "treats wildcard characters in the search literally" do
      create(:user, :volunteer_with_volunteer_program, name: "Marta Query")
      vol_login!(create(:user, :staff))
      get populate_users_volunteers_path(search: "%%%")
      expect(JSON.parse(response.body)["users"]).to eq([])
    end

    it "caps the number of results at 10" do
      create_list(:user, 15, :volunteer_with_volunteer_program, name: "Capped Person")
      vol_login!(create(:user, :staff))
      get populate_users_volunteers_path(search: "capped")
      expect(JSON.parse(response.body)["users"].size).to eq(10)
    end
  end

  describe "join_volunteer_program (POST only)", mutant_expression: "VolunteersController#join_volunteer_program" do
    %i[post].each do |verb|
      it "#{verb}: guest is sent to login with back_to" do
        send(verb, join_volunteer_program_volunteers_path)
        expect(response).to redirect_to(login_path)
        expect(Program.count).to eq(0)
      end

      it "#{verb}: a regular user is enrolled (active) and sent to the external HubSpot form" do
        user = create(:user, :regular_user)
        vol_login!(user)
        expect { send(verb, join_volunteer_program_volunteers_path) }.to change(Program, :count).by(1)
        expect(response).to redirect_to(HUBSPOT_URL)
        expect(flash[:notice]).to eq("You've joined the Volunteer Program")
        program = user.programs.last
        expect([program.program_type, program.active]).to eq([Program::VOLUNTEER, true])
        expect(user.reload.role).to eq("regular_user")
        expect(user.volunteer?).to be(true)
      end

      it "#{verb}: joining again keeps the one row and still sends the user to the form" do
        user = create(:user, :regular_user)
        create(:program, :volunteer_program, user: user, active: false)
        vol_login!(user)
        expect { send(verb, join_volunteer_program_volunteers_path) }.not_to change(Program, :count)
        expect(response).to redirect_to(HUBSPOT_URL)
        expect(flash[:notice]).to eq("You've joined the Volunteer Program")
        expect(user.programs.sole.active).to be(false)
      end

      %i[staff admin].each do |role|
        it "#{verb}: #{role} is enrolled like anyone else and keeps the role" do
          user = create(:user, role)
          vol_login!(user)
          expect { send(verb, join_volunteer_program_volunteers_path) }.to change(Program, :count).by(1)
          expect(response).to redirect_to(HUBSPOT_URL)
          expect(flash[:notice]).to eq("You've joined the Volunteer Program")
          expect(user.reload).to have_attributes(volunteer?: true, role: role.to_s)
        end
      end
    end

    # enrolment stays open and instant by design (an external form covers approval). the verb is POST only
    it "gives instant access to the volunteer area" do
      vol_login!(create(:user, :regular_user))
      post join_volunteer_program_volunteers_path
      get volunteer_tasks_path
      expect(response).to have_http_status(:ok)
    end

    it "does not enrol on a plain GET" do
      user = create(:user, :regular_user)
      vol_login!(user)
      expect { get "/volunteers/join_volunteer_program" }.not_to change(Program, :count)
      expect(flash[:notice]).not_to eq("You've joined the Volunteer Program")
    end

    it "does not duplicate the enrolment and still flashes success" do
      user = create(:user, :volunteer_with_volunteer_program)
      vol_login!(user)
      expect { post join_volunteer_program_volunteers_path }.not_to change(Program, :count)
      expect(flash[:notice]).to eq("You've joined the Volunteer Program")
    end

    it "does not reactivate an inactive membership" do
      user = create(:user, :unactive_volunteer_with_volunteer_program)
      vol_login!(user)
      post join_volunteer_program_volunteers_path
      expect(user.programs.sole.active).to be(false)
    end
  end

  describe "GET /volunteers/transcript", mutant_expression: "VolunteersController#transcript" do
    it "sends a guest to login with an alert" do
      get transcript_volunteers_path
      expect(response).to redirect_to(login_path)
      expect(flash[:alert]).to eq("Please sign in to view your volunteer transcript.")
    end

    it "renders a regular user's own transcript without the layout (no volunteer gate)" do
      user = create(:user, :regular_user)
      vol_login!(user)
      get transcript_volunteers_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<nav")
      expect(response.body).to include("CCs Earned")
      expect(response.body).not_to include("CC Points")
      expect(ivar(:@volunteer)).to eq(user)
    end

    it "shows the approved volunteer hours as a decimal, 0.0 without any" do
      user = create(:user, :regular_user)
      vol_login!(user)
      get transcript_volunteers_path
      expect(Nokogiri::HTML(response.body).at_css(".kpi-box div.fs-3").text.squish).to eq("0.0")

      task = create(:volunteer_task)
      create(:volunteer_hour, user: user, volunteer_task: task, approval: true, total_time: 1.75)
      create(:volunteer_hour, user: user, volunteer_task: task, approval: false, total_time: 8)
      get transcript_volunteers_path
      expect(Nokogiri::HTML(response.body).at_css(".kpi-box div.fs-3").text.squish).to eq("1.75")
    end

    it "names the Centre for Entrepreneurship and Engineering Design and its staff in English" do
      vol_login!(create(:user, :regular_user, name: "Ada Lovelace"))
      get transcript_volunteers_path(locale: "en")
      text = Nokogiri::HTML(response.body).text.squish
      expect(text).to include("Centre for Entrepreneurship and Engineering Design (CEED)")
      expect(text).to include("under the supervision of CEED staff at the University of Ottawa")
      expect(text).to include("Authorized Signatory / CEED Staff")
      expect(text).to include("Faculty of Engineering")
      expect(text).not_to match(/Richard|Brunsfield|Makerspace/)
    end

    it "shows the whole transcript in French on a French page" do
      vol_login!(create(:user, :regular_user, name: "Ada Lovelace"))
      get transcript_volunteers_path(locale: "fr")
      text = Nokogiri::HTML(response.body).text.squish
      expect(text).to include("Centre d'entrepreneuriat et de conception technique (CEED)")
      expect(text).to include("sous la supervision du personnel du CEED à l'Université d'Ottawa")
      expect(text).to include("Signataire autorisé / Personnel du CEED")
      expect(text).to include("Faculté de génie")
      expect(text).to include("Heures vérifiées")
      expect(text).not_to match(/Richard|Brunsfield|Makerspace|Verified Hours|Volunteer Name/)
      expect(Nokogiri::HTML(response.body).at_css("html")["lang"]).to eq("fr")
    end

    it "prints the French issue date without a leading zero on the day" do
      vol_login!(create(:user, :regular_user))
      travel_to Time.zone.local(2026, 12, 5, 12) do
        get transcript_volunteers_path(locale: "fr")
      end
      text = Nokogiri::HTML(response.body).text.squish
      expect(text).to include("5 décembre 2026")
      expect(text).not_to include("05 décembre")
    end

    it "names CEED as the space of a task that has none" do
      user = create(:user, :volunteer_with_volunteer_program)
      request = create(:volunteer_task_request, :approved, user: user)
      request.volunteer_task.update!(space: nil)
      vol_login!(user)
      get transcript_volunteers_path(locale: "en")
      cells = Nokogiri::HTML(response.body).css("tbody td").map { |td| td.text.squish }
      expect(cells).to include("CEED")
      expect(cells).not_to include("Makerspace")
    end

    it "lists a task with its space and dates in the page language" do
      user = create(:user, :volunteer_with_volunteer_program)
      create(:volunteer_task_request, :approved, user: user)
      vol_login!(user)
      get transcript_volunteers_path(locale: "fr")
      text = Nokogiri::HTML(response.body).text.squish
      expect(text).to include("1 tâche accomplie")
      expect(text).to include("Total des heures de bénévolat vérifiées")
      expect(text).not_to include("Task Completed")
    end

    it "links only the app's own stylesheets, none from another host" do
      vol_login!(create(:user, :regular_user))
      get transcript_volunteers_path
      hrefs = Nokogiri::HTML(response.body).css("link[rel=stylesheet]").map { |l| l["href"] }
      expect(hrefs).to include(a_string_matching(/volunteer_transcript.*\.css\z/))
      expect(hrefs).to all(start_with("/"))
    end

    it "computes totals from approved requests, approved hours and CC money" do
      user = create(:user, :volunteer_with_volunteer_program)
      create(:volunteer_hour, :approved1, user: user)
      create(:volunteer_hour, :not_processed, user: user)
      create(:cc_money, user: user, cc: 30)
      approved = create(:volunteer_task_request, :approved, user: user)
      create(:volunteer_task_request, :not_processed, user: user)
      vol_login!(user)
      get transcript_volunteers_path
      expect(ivar(:@total_hours)).to eq(10)
      expect(ivar(:@total_cc)).to eq(30)
      expect(ivar(:@approved_task_requests)).to eq([approved])
    end

    it "lets staff view another user's transcript via user_id" do
      target = create(:user, :volunteer_with_volunteer_program)
      vol_login!(create(:user, :staff))
      get transcript_volunteers_path(user_id: target.id)
      expect(ivar(:@volunteer)).to eq(target)
    end

    it "falls back to the staff user's own transcript for an unknown user_id" do
      staff = create(:user, :admin)
      vol_login!(staff)
      get transcript_volunteers_path(user_id: 999_999)
      expect(ivar(:@volunteer)).to eq(staff)
    end

    it "ignores user_id for non-staff" do
      target = create(:user, :volunteer_with_volunteer_program)
      me = create(:user, :volunteer_with_volunteer_program)
      vol_login!(me)
      get transcript_volunteers_path(user_id: target.id)
      expect(ivar(:@volunteer)).to eq(me)
    end
  end

  describe "GET /volunteers/my_stats", mutant_expression: "VolunteersController#my_stats" do
    it "shows the approved volunteer hours logged, 0.0 without any" do
      user = create(:user, :volunteer_with_volunteer_program)
      vol_login!(user)
      get my_stats_volunteers_path
      expect(Nokogiri::HTML(response.body).css(".h2").map { |h| h.text.squish }).to include("0.0")

      task = create(:volunteer_task)
      create(:volunteer_hour, user: user, volunteer_task: task, approval: true, total_time: 2.5)
      create(:volunteer_hour, user: user, volunteer_task: task, approval: nil, total_time: 8)
      get my_stats_volunteers_path
      expect(Nokogiri::HTML(response.body).css(".h2").map { |h| h.text.squish }).to include("2.5")
    end

    it "shows a skill without tracks as its name and count alone, with no empty box under them" do
      create(:skill, name: "Textiles")
      create(:training, skill: create(:skill, name: "Machine Shop"))
      vol_login!(create(:user, :volunteer_with_volunteer_program))

      get my_stats_volunteers_path

      cards = Nokogiri::HTML(response.body).css("#skills-pane .card:has(> .card-header h2)")
                      .index_by { |card| card.at_css("> .card-header h2").text.squish }
      expect(cards["Textiles"].at_css("> .card-header").text.squish).to eq("Textiles 0 tracks")
      expect(cards["Textiles"].css("> .card-body")).to be_empty
      expect(cards["Textiles"].at_css("> .card-header")["class"].split).to include("border-bottom-0")
      expect(cards["Machine Shop"].css("> .card-body .card").size).to eq(1)
      expect(cards["Machine Shop"].at_css("> .card-header")["class"].split).to include("border-bottom")
    end

    it "counts every approved request, not only the 15 of the page shown" do
      user = create(:user, :volunteer_with_volunteer_program)
      create_list(:volunteer_task_request, 16, :approved, user: user, volunteer_task: create(:volunteer_task))
      vol_login!(user)

      { 1 => 15, 2 => 1 }.each do |number, rows|
        get my_stats_volunteers_path(page: number)

        page = Nokogiri::HTML(response.body)
        cards = page.css(".row.g-3.mb-4 .card-body").to_h do |body|
          [body.at_css(".h6").xpath("text()").text.squish, body.at_css(".h2").text.squish]
        end
        expect(cards["Approved Tasks"]).to eq("16")
        expect(page.at_css("#history-tab .badge").text.squish).to eq("16")
        expect(page.css("#history-pane tbody tr").size).to eq(rows)
      end
    end

    it "paginates the user's approved processed requests" do
      user = create(:user, :volunteer_with_volunteer_program)
      create_list(:volunteer_task_request, 2, :approved, user: user)
      create(:volunteer_task_request, :rejected, user: user)
      create(:volunteer_task_request, :approved)
      vol_login!(user)
      get my_stats_volunteers_path
      expect(response).to have_http_status(:ok)
      expect(ivar(:@processed_volunteer_task_requests).size).to eq(2)
    end

    it "counts the learning modules of the next level and the share the user completed" do
      user = create(:user, :volunteer_with_volunteer_program)
      training = create(:training, skill: create(:skill))
      session = create(:training_session, training: training, level: "Beginner")
      create(:certification, user: user, training: training, training_session: session, level: "Beginner")
      create(:learning_module, training: training, level: "Beginner")
      done = create(:learning_module, training: training, level: "Intermediate")
      create(:learning_module, training: training, level: "Intermediate")
      create(:learning_module_track, :completed, user: user, learning_module: done)
      vol_login!(user)

      get my_stats_volunteers_path

      page = Nokogiri::HTML(response.body)
      bar = page.at_css(%(.progress[aria-label="#{I18n.t("common.names.progress_modules")}"]))
      expect(bar["aria-valuenow"]).to eq("50")
      expect(page.text.squish).to include("1 / 2")
    end
  end

  describe "shadowing" do
    let!(:makerspace) { Space.find_by("LOWER(name) = ?", "makerspace") || create(:space, name: "Makerspace") }
    let(:staff) { create(:user, :staff) }
    let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }
    let(:event) { double("event", id: "evt-123", status: "confirmed") }

    describe "GET shadowing_shifts", mutant_expression: "VolunteersController#shadowing_shifts" do
      it "shows the user's own future shifts and every future shift" do
        mine = ShadowingHour.create!(user: volunteer, space: makerspace, start_time: 1.day.from_now, end_time: 2.days.from_now, event_id: "a")
        theirs = ShadowingHour.create!(user: staff, space: makerspace, start_time: 1.day.from_now, end_time: 2.days.from_now, event_id: "b")
        ShadowingHour.create!(user: volunteer, space: makerspace, start_time: 3.days.ago, end_time: 2.days.ago, event_id: "c")
        vol_login!(volunteer)
        get shadowing_shifts_volunteers_path
        expect(ivar(:@shifts)).to eq([mine])
        expect(ivar(:@all_shifts)).to contain_exactly(mine, theirs)
      end
    end

    describe "GET shadowing_shifts with a stored shift missing its start time",
      mutant_expression: "VolunteersController#shadowing_shifts" do
      it "renders the page and leaves that shift out of both lists" do
        whole = ShadowingHour.create!(user: staff, space: makerspace, start_time: 1.day.from_now, end_time: 2.days.from_now, event_id: "a")
        broken = ShadowingHour.create!(user: staff, space: makerspace, start_time: 1.day.from_now, end_time: 2.days.from_now, event_id: "b")
        broken.update_columns(start_time: nil)
        vol_login!(staff)
        get shadowing_shifts_volunteers_path
        expect(response).to have_http_status(:ok)
        expect(ivar(:@shifts)).to eq([whole])
        expect(ivar(:@all_shifts)).to eq([whole])
      end
    end

    describe "POST create_event", mutant_expression: "VolunteersController#create_event" do
      let(:params) do
        { space: "makerspace", datepicker_start: "2030-05-06 09:00", datepicker_end: "2030-05-06 11:30", user_id: volunteer.id }
      end

      before { vol_login!(staff) }

      it "stores the shift with the id its calendar event will have, queues the event and redirects to the calendar" do
        expect { post create_event_volunteers_path, params: params }
          .to change(ShadowingHour, :count).by(1).and have_enqueued_job(GoogleCalendar::ShadowingPushJob)
        expect(response).to redirect_to(calendar_volunteers_path)
        expect(flash[:notice]).to eq("The shadowing shift has been added")
        shift = ShadowingHour.last
        expect([shift.user_id, shift.space_id]).to eq([volunteer.id, makerspace.id])
        expect(shift.event_id).to match(/\A[0-9a-f]{32}\z/)
        expect(shift.start_time.strftime("%H:%M")).to eq("09:00")
        expect(shift.end_time.strftime("%H:%M")).to eq("11:30")
        expect(GoogleCalendar::ShadowingPushJob).to have_been_enqueued.with(shift.id)
      end

      it "does not reach Google itself, and records the event as waiting until the job has created it" do
        expect(ShadowingHour).not_to receive(:create_event)
        post create_event_volunteers_path, params: params
        expect(GoogleCalendar::PendingChange.where(action: "shadow_push").pluck(:shadowing_hour_id)).to eq([ShadowingHour.last.id])
      end

      it "creates the calendar event under the shift's id when the queued job runs" do
        expect(ShadowingHour).to receive(:create_event)
          .with("2030-05-06T09:00:00", "2030-05-06T11:30:00", volunteer, "makerspace", /\A[0-9a-f]{32}\z/).and_return(event)
        perform_enqueued_jobs { post create_event_volunteers_path, params: params }
        expect(GoogleCalendar::PendingChange.count).to eq(0)
      end

      it "rolls back the shift when the record of its pending calendar event cannot be stored" do
        allow(GoogleCalendar::PendingChange).to receive(:ask_shadow_push)
          .and_raise(ActiveRecord::StatementInvalid, "insert failed")
        post create_event_volunteers_path, params: params
        expect(response).to have_http_status(:internal_server_error)
        expect(ShadowingHour.count).to eq(0)
        expect(GoogleCalendar::ShadowingPushJob).not_to have_been_enqueued
      end

      it "keeps the shift and tells the staff member when the job cannot be queued; the resend job takes it up later" do
        allow(GoogleCalendar::ShadowingPushJob).to receive(:perform_later).and_raise(ActiveRecord::ConnectionNotEstablished)
        expect { post create_event_volunteers_path, params: params }.to change(ShadowingHour, :count).by(1)
        expect(response).to redirect_to(calendar_volunteers_path)
        expect(flash[:alert]).to eq(I18n.t("errors.volunteers.calendar_event_missing"))
        expect(GoogleCalendar::PendingChange.where(action: "shadow_push").count).to eq(1)

        allow(GoogleCalendar::ShadowingPushJob).to receive(:perform_later).and_call_original
        GoogleCalendar::PendingChange.update_all(updated_at: 1.hour.ago)
        expect { GoogleCalendar::ResendJob.perform_now }.to have_enqueued_job(GoogleCalendar::ShadowingPushJob).with(ShadowingHour.last.id)
      end

      it "rejects an unknown space name without calling Google" do
        expect(ShadowingHour).not_to receive(:create_event)
        post create_event_volunteers_path, params: params.merge(space: "garage")
        expect(response).to redirect_to(calendar_volunteers_path)
        expect(flash[:alert]).to eq("Choose a space (Makerspace or Brunsfield Centre) for the shadowing shift.")
      end

      it "says which of the dates or the volunteer is missing" do
        expect(ShadowingHour).not_to receive(:create_event)
        dates = "Choose a valid start and end date and time for the shadowing shift."
        post create_event_volunteers_path, params: params.except(:datepicker_end)
        expect(flash[:alert]).to eq(dates)
        post create_event_volunteers_path, params: params.merge(datepicker_start: "not a date")
        expect(flash[:alert]).to eq(dates)
        post create_event_volunteers_path, params: params.except(:user_id)
        expect(flash[:alert]).to eq("Choose the volunteer who will shadow.")
      end

      it "answers in French when the locale is French" do
        expect(ShadowingHour).not_to receive(:create_event)
        post create_event_volunteers_path, params: params.merge(space: "garage", locale: "fr")
        expect(flash[:alert]).to eq(I18n.t("errors.volunteers.no_space", locale: :fr))
      end

      it "404s for a nonexistent user_id" do
        post create_event_volunteers_path, params: params.merge(user_id: 999_999)
        expect(response).to have_http_status(:not_found)
      end

      # POST only (the GET route is gone), and the target must be a volunteer-program member
      it "refuses to book a shift for a non-volunteer user" do
        expect(ShadowingHour).not_to receive(:create_event)
        regular = create(:user, :regular_user)
        expect { post create_event_volunteers_path, params: params.merge(user_id: regular.id) }
          .not_to change(ShadowingHour, :count)
        expect(response).to redirect_to(calendar_volunteers_path)
        expect(flash[:alert]).to eq("Shadowing shifts can only be booked for volunteers.")
      end

      it "refuses to book a shift for a staff member who is not in the volunteer program" do
        expect(ShadowingHour).not_to receive(:create_event)
        expect { post create_event_volunteers_path, params: params.merge(user_id: staff.id) }
          .not_to change(ShadowingHour, :count)
      end

      it "is not routable by GET" do
        expect(ShadowingHour).not_to receive(:create_event)
        expect { get "/volunteers/create_event", params: params }.not_to change(ShadowingHour, :count)
        expect(response).to have_http_status(:not_found)
      end

      it "refuses a volunteer, who cannot book shifts even for themselves" do
        vol_login!(volunteer)
        expect(ShadowingHour).not_to receive(:create_event)
        expect { post create_event_volunteers_path, params: params }.not_to change(ShadowingHour, :count)
        expect(response).to redirect_to(root_path)
      end

      # the space is looked up first, so no calendar event is created when it is missing
      it "refuses with a message, without calling Google, when no Space matches the name" do
        Space.where("LOWER(name) = 'makerspace'").destroy_all
        expect(ShadowingHour).not_to receive(:create_event)
        expect { post create_event_volunteers_path, params: params }.not_to change(ShadowingHour, :count)
        expect(response).to redirect_to(calendar_volunteers_path)
        expect(flash[:alert]).to eq("The selected space was not found.")
      end

      it "accepts 'brunsfield centre' as a space" do
        brunsfield = create(:space, name: "Brunsfield Centre")
        expect(ShadowingHour).to receive(:create_event).with(anything, anything, volunteer, "brunsfield centre", anything).and_return(event)
        perform_enqueued_jobs { post create_event_volunteers_path, params: params.merge(space: "brunsfield centre") }
        expect(ShadowingHour.last.space_id).to eq(brunsfield.id)
      end
    end

    describe "DELETE delete_event", mutant_expression: "VolunteersController#delete_event" do
      let!(:shift) { ShadowingHour.create!(user: volunteer, space: makerspace, start_time: 1.day.from_now, end_time: 2.days.from_now, event_id: "evt-9") }

      before { vol_login!(staff) }

      it "deletes the calendar event (by the space's name) and the row" do
        expect(ShadowingHour).to receive(:delete_event).with("evt-9", makerspace.name).and_return(double)
        expect { delete delete_event_volunteers_path(event_id: "evt-9") }.to change(ShadowingHour, :count).by(-1)
        expect(response).to redirect_to(calendar_volunteers_path)
        expect(flash[:notice]).to eq("This shift has been cancelled.")
      end

      it "does nothing on a plain GET (state change needs DELETE)" do
        expect(ShadowingHour).not_to receive(:delete_event)
        expect { get "/volunteers/delete_event", params: { event_id: "evt-9" } }.not_to change(ShadowingHour, :count)
        expect(flash[:notice]).not_to eq("This shift has been cancelled.")
      end

      it "keeps the row and alerts when Google returns 'error'" do
        allow(ShadowingHour).to receive(:delete_event).and_return("error")
        expect { delete delete_event_volunteers_path(event_id: "evt-9") }.not_to change(ShadowingHour, :count)
        expect(flash[:alert]).to eq("The shift could not be removed from the calendar, so it was not cancelled. Try again in a moment.")
      end

      it "tells the staff member the shift was not found when another request cancelled it first" do
        stale = ShadowingHour.find(shift.id)
        ShadowingHour.where(id: shift.id).delete_all
        allow(ShadowingHour).to receive(:find_by).with(event_id: "evt-9").and_return(stale)
        expect(ShadowingHour).not_to receive(:delete_event)
        delete delete_event_volunteers_path(event_id: "evt-9")
        expect(response).to redirect_to(calendar_volunteers_path)
        expect(flash[:alert]).to eq("This shift has not been found. It may already have been cancelled.")
      end

      it "alerts for an unknown or missing event_id without calling Google" do
        expect(ShadowingHour).not_to receive(:delete_event)
        delete delete_event_volunteers_path(event_id: "nope")
        expect(flash[:alert]).to eq("This shift has not been found. It may already have been cancelled.")
        delete delete_event_volunteers_path
        expect(flash[:alert]).to eq("This shift has not been found. It may already have been cancelled.")
        expect(response).to redirect_to(calendar_volunteers_path)
      end
    end
  end

  describe "the Add Shadowing Shift button on My shifts",
    mutant_expression: "VolunteersController#shadowing_shifts" do
    def add_button
      Nokogiri::HTML(response.body).css("a[href='#{new_event_volunteers_path}']").map { |link| link.text.squish }
    end

    it "is not offered to a volunteer" do
      vol_sign_in_as(:volunteer)

      get shadowing_shifts_volunteers_path

      expect(response).to have_http_status(:ok)
      expect(add_button).to be_empty
    end

    # With a shift listed, the page has no empty state, whose own link has the same text and address.
    it "is offered to staff in the page header" do
      staff = vol_sign_in_as(:staff)
      ShadowingHour.create!(user: staff, space: create(:space), event_id: "a",
                            start_time: 1.day.from_now, end_time: 2.days.from_now)

      get shadowing_shifts_volunteers_path

      expect(add_button.count("Add Shadowing Shift")).to eq(1)
    end
  end
end
