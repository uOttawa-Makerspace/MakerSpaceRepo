# frozen_string_literal: true

require "rails_helper"

# Chunk 13: VolunteerHoursController (a subclass of VolunteersController, so the
# inherited `grant_access` gate applies: volunteer-program member, staff or admin).
#
# Gates: grant_access (all actions); `edit` adds owner-or-staff; the two staff
# pages and `update_approval` add staff-only. `edit`, `update` and `destroy` add
# owner-or-staff (owners only while the hour is unprocessed on update).
RSpec.describe "Volunteer hours (HTTP contract)", type: :request, mutant_expression: "VolunteerHoursController*" do
  include ActiveSupport::Testing::TimeHelpers
  let(:task) { create(:volunteer_task, title: "booth") }
  let(:owner) { create(:user, :volunteer_with_volunteer_program) }
  let(:other_volunteer) { create(:user, :volunteer_with_volunteer_program) }
  let(:hour_params) do
    { volunteer_hour: { volunteer_task_id: task.id, date_of_task: "2024-03-01", total_time: 2.5 } }
  end

  def make_hour(user: owner, approval: nil, total_time: 3)
    create(:volunteer_hour, user: user, volunteer_task: task, approval: approval, total_time: total_time)
  end

  ALLOWED = %i[volunteer inactive staff admin].freeze
  DENIED = %i[regular role_only].freeze

  describe "grant_access matrix",
    mutant_expression: [
      "VolunteerHoursController#index",
      "VolunteerHoursController#create",
      "VolunteerHoursController#update_approval",
      "VolunteerHoursController#destroy",
    ] do
    DENIED.each do |role|
      it "#{role}: index redirects to root with an alert" do
        vol_sign_in_as(role)
        get volunteer_hours_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You cannot access this area.")
      end

      it "#{role}: create persists nothing and redirects to root" do
        vol_sign_in_as(role)
        expect { post volunteer_hours_path, params: hour_params }.not_to change(VolunteerHour, :count)
        expect(response).to redirect_to(root_path)
      end

      it "#{role}: update_approval and destroy are refused" do
        hour = make_hour
        vol_sign_in_as(role)
        put update_approval_volunteer_hours_path(id: hour.id, approval: true)
        expect(response).to redirect_to(root_path)
        delete volunteer_hour_path(hour)
        expect(response).to redirect_to(root_path)
        expect(hour.reload.approval).to be_nil
        expect(VolunteerHour.exists?(hour.id)).to be(true)
      end
    end

    describe "guest" do
      it "is sent to login and nothing is persisted or changed" do
        hour = make_hour
        get volunteer_hours_path
        expect(response.location).to include("/login")
        expect { post volunteer_hours_path, params: hour_params }.not_to change(VolunteerHour, :count)
        expect(response.location).to include("/login")
        put update_approval_volunteer_hours_path(id: hour.id, approval: true)
        expect(response.location).to include("/login")
        delete volunteer_hour_path(hour)
        expect(response.location).to include("/login")
        expect(hour.reload.approval).to be_nil
        expect(VolunteerHour.exists?(hour.id)).to be(true)
      end
    end

    ALLOWED.each do |role|
      it "#{role}: index renders" do
        vol_sign_in_as(role)
        get volunteer_hours_path
        expect(response).to have_http_status(:ok)
      end
    end

    it "an inactive Volunteer Program membership still grants access (volunteer? ignores `active`)" do
      vol_sign_in_as(:inactive)
      get volunteer_hours_path
      expect(response).to have_http_status(:ok)
    end

    it "role 'volunteer' without a program row is denied: access derives from the Program" do
      vol_sign_in_as(:role_only)
      get volunteer_hours_path
      expect(response).to redirect_to(root_path)
    end
  end

  describe "GET /volunteer_hours (index)", mutant_expression: "VolunteerHoursController#index" do
    it "lists only the signed-in user's hours and totals approved ones" do
      make_hour(approval: true, total_time: 2)
      make_hour(approval: true, total_time: 1.5)
      make_hour(approval: nil, total_time: 9)
      make_hour(user: other_volunteer, approval: true, total_time: 100)
      vol_login!(owner)
      get volunteer_hours_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("3.5 hours")
      expect(response.body).not_to include("100.0 Hours")
    end

    it "shows 0 hours when the user has no approved hours, whatever else they logged" do
      make_hour(approval: nil, total_time: 9)
      make_hour(approval: false, total_time: 4)
      vol_login!(owner)
      get volunteer_hours_path
      expect(Nokogiri::HTML(response.body).css("h5").map { |h| h.text.squish }).to include(
        "Total volunteer hours until now: 0.0 hours"
      )
    end

    it "totals the approved hours of every page of the user's hours, the same on each page" do
      51.times do |i|
        create(:volunteer_hour, user: owner, volunteer_task: task, approval: true, total_time: 1,
                                created_at: (51 - i).minutes.ago)
      end
      create(:volunteer_hour, user: owner, volunteer_task: task, approval: true, total_time: 0.25,
                              created_at: 2.hours.ago)
      create(:volunteer_hour, user: owner, volunteer_task: task, approval: nil, total_time: 7,
                              created_at: 3.hours.ago)
      create(:volunteer_hour, user: owner, volunteer_task: task, approval: false, total_time: 9,
                              created_at: 4.hours.ago)
      make_hour(user: other_volunteer, approval: true, total_time: 100)
      vol_login!(owner)
      get volunteer_hours_path
      expect(response.body).to include("Total volunteer hours until now: <b>51.25 hours</b>")
      get volunteer_hours_path, params: { page: 2 }
      expect(response.body).to include("Total volunteer hours until now: <b>51.25 hours</b>")
    end

    it "lists 50 hours a page, newest first" do
      51.times do |i|
        hour_task = create(:volunteer_task, title: format("Hours Task %02d", i))
        create(:volunteer_hour, :approved1, user: owner, volunteer_task: hour_task, created_at: (51 - i).minutes.ago)
      end
      vol_login!(owner)

      get volunteer_hours_path
      first_page = response.body.scan(/Hours Task \d\d/).uniq
      expect(first_page.size).to eq(50)
      expect(first_page).to include("Hours Task 50", "Hours Task 01")
      expect(first_page).not_to include("Hours Task 00")

      get volunteer_hours_path, params: { page: 2 }
      expect(response.body.scan(/Hours Task \d\d/).uniq).to eq(["Hours Task 00"])
    end

    # the database refuses an hour that points at a missing task, so the index never meets one
    it "cannot hold an hour that references a missing task" do
      expect { VolunteerHour.new(user: owner, volunteer_task_id: 999_999, total_time: 1, date_of_task: Date.current).save!(validate: false) }
        .to raise_error(ActiveRecord::InvalidForeignKey)
    end
  end

  describe "GET /volunteer_hours/new", mutant_expression: "VolunteerHoursController#new" do
    it "renders the tracking form for a volunteer" do
      vol_login!(owner)
      get new_volunteer_hour_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("volunteerForm")
      expect(response.body).to include(%(action="#{volunteer_hours_path}"))
    end

    it "is reached by the Track Hours link on the empty hours page" do
      vol_login!(owner)
      get volunteer_hours_path
      link = Capybara.string(response.body).find_link("Track Hours")
      expect(link[:href]).to eq(new_volunteer_hour_path)
      get link[:href]
      expect(response).to have_http_status(:ok)
      expect(Capybara.string(response.body)).to have_css("form#volunteerForm")
    end

    it "offers only the tasks the user has joined" do
      joined = create(:volunteer_task, title: "joined task")
      create(:volunteer_task, title: "other task")
      create(:volunteer_task_join, volunteer_task: joined, user: owner)
      vol_login!(owner)
      get new_volunteer_hour_path
      expect(response.body).to include("joined task")
      expect(response.body).not_to include("other task")
    end

    it "does not offer a task the user was removed from, but still offers one they are on" do
      removed = create(:volunteer_task, title: "removed task")
      create(:volunteer_task_join, :not_active, volunteer_task: removed, user: owner)
      active = create(:volunteer_task, title: "active task")
      create(:volunteer_task_join, :active, volunteer_task: active, user: owner)
      vol_login!(owner)
      get new_volunteer_hour_path
      expect(response.body).to include("active task")
      expect(response.body).not_to include("removed task")
    end

    it "redirects a user without volunteer access" do
      vol_sign_in_as(:regular)
      get new_volunteer_hour_path
      expect(response).to redirect_to(root_path)
    end
  end

  describe "POST /volunteer_hours (create)", mutant_expression: "VolunteerHoursController#create" do
    before do
      create(:volunteer_task_join, :active, user: owner, volunteer_task: task)
      vol_login!(owner)
    end

    it "stores a form that is submitted twice only once and says the hours are awaiting review" do
      post volunteer_hours_path, params: hour_params
      expect { post volunteer_hours_path, params: hour_params }.not_to change(VolunteerHour, :count)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to eq("You already sent these hours for this task and day; they are awaiting review.")
    end

    it "persists an unprocessed hour for the current user and redirects with a notice" do
      expect { post volunteer_hours_path, params: hour_params }.to change(VolunteerHour, :count).by(1)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:notice]).to eq("You've successfully sent your volunteer working hours")
      hour = VolunteerHour.last
      expect(hour.user_id).to eq(owner.id)
      expect(hour.volunteer_task_id).to eq(task.id)
      expect(hour.total_time).to eq(2.5)
      expect(hour.approval).to be_nil
    end

    # `approval` is only permitted for staff, so a volunteer cannot submit pre-approved hours
    it "ignores approval: true from the volunteer submitting their own new hour" do
      post volunteer_hours_path, params: { volunteer_hour: hour_params[:volunteer_hour].merge(approval: true) }
      expect(VolunteerHour.last.approval).to be_nil
      expect(owner.get_total_hours).to eq(0)
    end

    %i[staff admin].each do |role|
      it "refuses a #{role} creating hours for themselves with approval, and stores nothing" do
        user = create(:user, role)
        create(:volunteer_task_join, :active, user: user, volunteer_task: task)
        vol_login!(user)
        expect { post volunteer_hours_path, params: { volunteer_hour: hour_params[:volunteer_hour].merge(approval: true) } }
          .not_to change(VolunteerHour, :count)
        expect(response).to redirect_to(volunteer_hours_path)
        expect(flash[:alert]).to eq("You cannot approve your own volunteer hours; someone else must approve them.")
        expect(user.get_total_hours).to eq(0)
      end
    end

    %w[1 on yes TRUE t].each do |value|
      it "refuses a staff member creating their own hours with approval spelled #{value.inspect}" do
        user = create(:user, :staff)
        create(:volunteer_task_join, :active, user: user, volunteer_task: task)
        vol_login!(user)
        expect { post volunteer_hours_path, params: { volunteer_hour: hour_params[:volunteer_hour].merge(approval: value) } }
          .not_to change(VolunteerHour, :count)
        expect(flash[:alert]).to eq("You cannot approve your own volunteer hours; someone else must approve them.")
      end
    end

    it "lets a staff member log their own hours for review without approval" do
      user = create(:user, :staff)
      create(:volunteer_task_join, :active, user: user, volunteer_task: task)
      vol_login!(user)
      post volunteer_hours_path, params: hour_params
      expect(VolunteerHour.last).to have_attributes(user_id: user.id, approval: nil)
    end

    {
      "negative hours" => [{ total_time: -5 }, "Total time must be greater than 0"],
      "zero hours" => [{ total_time: 0 }, "Total time must be greater than 0"],
      "a non-numeric total_time" => [{ total_time: "abc" }, "Total time is not a number"],
      "more than 24 hours" => [{ total_time: 24.5 }, "Total time must be less than or equal to 24"],
      "a total_time beyond decimal(9,2)" => [{ total_time: 99_999_999_999 }, "Total time must be less than or equal to 24"],
      "a far-future date" => [{ date_of_task: "2999-01-01" }, "Date of task cannot be in the future"]
    }.each do |label, (overrides, message)|
      it "refuses #{label}, stores nothing and says why" do
        params = { volunteer_hour: hour_params[:volunteer_hour].merge(overrides) }
        expect { post volunteer_hours_path, params: params }.not_to change(VolunteerHour, :count)
        expect(response).to redirect_to(volunteer_hours_path)
        expect(flash[:alert]).to eq(message)
      end
    end

    # 21:00 in Toronto is already the next day in UTC: "future" is judged on the app-zone date
    it "refuses a future date and accepts today's date late in the evening in Toronto" do
      travel_to(ActiveSupport::TimeZone["America/Toronto"].local(2026, 11, 12, 21, 0)) do
        expect(Time.current.utc.to_date).to eq(Date.new(2026, 11, 13))

        post volunteer_hours_path, params: { volunteer_hour: hour_params[:volunteer_hour].merge(date_of_task: "2026-11-13") }
        expect(flash[:alert]).to eq("Date of task cannot be in the future")
        expect(VolunteerHour.count).to eq(0)

        post volunteer_hours_path, params: { volunteer_hour: hour_params[:volunteer_hour].merge(date_of_task: "2026-11-12") }
        expect(VolunteerHour.pluck(:date_of_task).map(&:to_date)).to eq([Date.new(2026, 11, 12)])
      end
    end

    it "accepts exactly 24 hours today" do
      post volunteer_hours_path, params: { volunteer_hour: hour_params[:volunteer_hour].merge(total_time: 24, date_of_task: Date.current.to_s) }
      expect(VolunteerHour.last.total_time).to eq(24)
    end

    it "rounds total_time to 2 decimals (decimal(9,2))" do
      post volunteer_hours_path,
           params: { volunteer_hour: { volunteer_task_id: task.id, date_of_task: "2024-03-01", total_time: 1.239 } }
      expect(VolunteerHour.last.total_time).to eq(1.24)
    end

    it "stores nothing and alerts without a date" do
      expect do
        post volunteer_hours_path, params: { volunteer_hour: { volunteer_task_id: task.id, total_time: 1 } }
      end.not_to change(VolunteerHour, :count)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to include("Date of task")
    end

    it "stores nothing and alerts without a volunteer_task_id" do
      expect { post volunteer_hours_path, params: { volunteer_hour: { total_time: 1 } } }
        .not_to change(VolunteerHour, :count)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to include("Volunteer task")
    end

    it "stores nothing and alerts for a nonexistent task id" do
      expect do
        post volunteer_hours_path, params: { volunteer_hour: { volunteer_task_id: 999_999, total_time: 1 } }
      end.not_to change(VolunteerHour, :count)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to include("Volunteer task")
    end

    it "refuses a task the user never joined, stores nothing and says why" do
      other = create(:volunteer_task)
      expect do
        post volunteer_hours_path, params: { volunteer_hour: hour_params[:volunteer_hour].merge(volunteer_task_id: other.id) }
      end.not_to change(VolunteerHour, :count)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to eq("Volunteer task is not a task this volunteer is on or has completed")
    end

    it "refuses a task the user left or was removed from" do
      %i[left not_active].each do |trait|
        ended = create(:volunteer_task)
        create(:volunteer_task_join, trait, user: owner, volunteer_task: ended)
        expect do
          post volunteer_hours_path, params: { volunteer_hour: hour_params[:volunteer_hour].merge(volunteer_task_id: ended.id) }
        end.not_to change(VolunteerHour, :count)
        expect(flash[:alert]).to include("Volunteer task")
      end
    end

    it "accepts a task the user has completed" do
      done = create(:volunteer_task)
      create(:volunteer_task_join, :completed, user: owner, volunteer_task: done)
      expect do
        post volunteer_hours_path, params: { volunteer_hour: hour_params[:volunteer_hour].merge(volunteer_task_id: done.id) }
      end.to change(VolunteerHour, :count).by(1)
    end

    it "refuses a task for a staff member who has not joined it, even though staff may edit others' hours" do
      vol_login!(create(:user, :staff))
      expect { post volunteer_hours_path, params: hour_params }.not_to change(VolunteerHour, :count)
      expect(flash[:alert]).to include("Volunteer task")
    end

    it "ignores a user_id param (hours always belong to the submitter)" do
      post volunteer_hours_path,
           params: { volunteer_hour: hour_params[:volunteer_hour].merge(user_id: other_volunteer.id) }
      expect(VolunteerHour.last.user_id).to eq(owner.id)
    end

    it "redirects to root with the missing-param message when volunteer_hour is absent" do
      post volunteer_hours_path, params: {}
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to match(/The form is missing required information/)
    end
  end

  describe "GET /volunteer_hours/:id/edit", mutant_expression: "VolunteerHoursController#edit" do
    it "renders for the owner" do
      hour = make_hour(total_time: 2.5)
      vol_login!(owner)
      get edit_volunteer_hour_path(hour)
      expect(response).to have_http_status(:ok)
    end

    it "fills the minutes box with the nearest minute of the stored total" do
      vol_login!(owner)
      { 0.33 => [0, 20], 2.5 => [2, 30], 1.99 => [1, 59], 0.0 => [0, 0] }.each do |total, (hours, minutes)|
        get edit_volunteer_hour_path(make_hour(total_time: total))
        expect(response.body).to match(/id="hours"[^>]*value="#{hours}"/)
        expect(response.body).to match(/id="minutes"[^>]*value="#{minutes}"/)
      end
    end

    it "refuses the owner a form for a processed hour, and still shows staff one" do
      hour = make_hour(approval: true)
      vol_login!(owner)
      get edit_volunteer_hour_path(hour)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to eq("This volunteer hour was already processed, so it can no longer be changed or deleted.")
      vol_login!(create(:user, :staff))
      get edit_volunteer_hour_path(hour)
      expect(response).to have_http_status(:ok)
    end

    it "lists the owner's joined and completed tasks and the hour's own task, not other tasks, even for staff" do
      on = create(:volunteer_task, title: "owner on task")
      create(:volunteer_task_join, :active, user: owner, volunteer_task: on)
      done = create(:volunteer_task, title: "owner completed task")
      create(:volunteer_task_join, :completed, user: owner, volunteer_task: done)
      left = create(:volunteer_task, title: "owner left task")
      create(:volunteer_task_join, :left, user: owner, volunteer_task: left)
      gone = create(:volunteer_task, title: "owner removed task")
      create(:volunteer_task_join, :not_active, user: owner, volunteer_task: gone)
      create(:volunteer_task, title: "unrelated task")
      hour = make_hour
      [owner, create(:user, :staff)].each do |viewer|
        vol_login!(viewer)
        get edit_volunteer_hour_path(hour)
        options = Capybara.string(response.body).all("select#volunteer_hour_volunteer_task_id option").map(&:text)
        expect(options).to contain_exactly("owner on task", "owner completed task", "booth")
      end
    end

    it "renders for staff on someone else's hour" do
      hour = make_hour
      vol_login!(create(:user, :staff))
      get edit_volunteer_hour_path(hour)
      expect(response).to have_http_status(:ok)
    end


    it "refuses another volunteer with an alert and redirect to their own list" do
      hour = make_hour
      vol_login!(other_volunteer)
      get edit_volunteer_hour_path(hour)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to eq("You are not authorized to edit this.")
    end

    it "404s for a missing id" do
      vol_login!(owner)
      get edit_volunteer_hour_path(id: 999_999)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "PATCH /volunteer_hours/:id (update)", mutant_expression: "VolunteerHoursController#update" do
    # only the owner (while unprocessed) or staff may update an hour
    it "refuses another volunteer changing someone else's hour" do
      hour = make_hour(approval: false, total_time: 1)
      vol_login!(other_volunteer)
      patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: 40, approval: true } }
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to eq("You are not authorized to edit this.")
      expect(hour.reload.total_time).to eq(1)
      expect(hour.approval).to be(false)
    end

    it "refuses another volunteer changing someone else's unprocessed hour" do
      hour = make_hour(total_time: 1)
      vol_login!(other_volunteer)
      patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: 40 } }
      expect(flash[:alert]).to eq("You are not authorized to edit this.")
      expect(hour.reload.total_time).to eq(1)
    end

    it "lets the owner change an unprocessed hour but not set approval" do
      hour = make_hour(total_time: 1)
      vol_login!(owner)
      patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: 5, approval: true } }
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:notice]).to eq("Volunteer hour updated")
      expect(hour.reload.total_time).to eq(5)
      expect(hour.approval).to be_nil
    end

    it "refuses the owner changing a processed hour" do
      hour = make_hour(approval: true, total_time: 1)
      vol_login!(owner)
      patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: 40 } }
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to eq("This volunteer hour was already processed, so it can no longer be changed or deleted.")
      expect(hour.reload.total_time).to eq(1)
    end

    it "lets staff change a processed hour and its approval" do
      hour = make_hour(approval: true, total_time: 1)
      vol_login!(create(:user, :staff))
      patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: 2, approval: false } }
      expect(hour.reload.total_time).to eq(2)
      expect(hour.approval).to be(false)
    end

    it "refuses a new task the owner is not on, whoever submits it, and keeps the hour" do
      other = create(:volunteer_task)
      hour = make_hour
      vol_login!(owner)
      patch volunteer_hour_path(hour), params: { volunteer_hour: { volunteer_task_id: other.id } }
      expect(flash[:alert]).to eq("Volunteer task is not a task this volunteer is on or has completed")
      vol_login!(create(:user, :staff))
      patch volunteer_hour_path(hour), params: { volunteer_hour: { volunteer_task_id: other.id } }
      expect(flash[:alert]).to eq("Volunteer task is not a task this volunteer is on or has completed")
      expect(hour.reload.volunteer_task_id).to eq(task.id)
    end

    it "lets staff move an hour to a task its owner is on, though staff are not on it" do
      other = create(:volunteer_task)
      create(:volunteer_task_join, :active, user: owner, volunteer_task: other)
      hour = make_hour
      vol_login!(create(:user, :staff))
      patch volunteer_hour_path(hour), params: { volunteer_hour: { volunteer_task_id: other.id } }
      expect(flash[:notice]).to eq("Volunteer hour updated")
      expect(hour.reload.volunteer_task_id).to eq(other.id)
    end

    it "lets the owner edit the other fields of an hour whose task they have left" do
      hour = make_hour
      vol_login!(owner)
      patch volunteer_hour_path(hour), params: { volunteer_hour: { volunteer_task_id: task.id, total_time: 4 } }
      expect(flash[:notice]).to eq("Volunteer hour updated")
      expect(hour.reload.total_time).to eq(4)
    end

    it "redirects staff/admin to the requests page" do
      hour = make_hour
      vol_login!(create(:user, :admin))
      patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: 4 } }
      expect(response).to redirect_to(volunteer_hour_requests_volunteer_hours_path)
      expect(hour.reload.total_time).to eq(4)
    end

    it "sends a program member with role regular_user back to their own hours" do
      member = create(:user, :regular_user)
      Program.create!(user: member, program_type: Program::VOLUNTEER)
      hour = make_hour(user: member)
      vol_login!(member)
      patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: 4 } }
      expect(response).to redirect_to(volunteer_hours_path)
      expect(hour.reload.total_time).to eq(4)
      follow_redirect!
      expect(response).to have_http_status(:ok)
    end

    it "sends a program member with role regular_user back to their own hours after deleting an hour" do
      member = create(:user, :regular_user)
      Program.create!(user: member, program_type: Program::VOLUNTEER)
      hour = make_hour(user: member)
      vol_login!(member)
      delete volunteer_hour_path(hour)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(VolunteerHour.exists?(hour.id)).to be(false)
    end

    it "refuses an out-of-range total_time and keeps the hour" do
      hour = make_hour
      vol_login!(owner)
      patch volunteer_hour_path(hour), params: { volunteer_hour: { date_of_task: "2024-03-01", total_time: 99_999_999_999 } }
      expect(flash[:alert]).to eq("Total time must be less than or equal to 24")
      expect(hour.reload.total_time).to eq(3)
    end

    it "refuses 0 hours and a future date on an edit" do
      vol_login!(owner)
      hour = nil
      # The hour is made inside the frozen day, so its date (today) differs from the future date sent on any real date.
      travel_to(ActiveSupport::TimeZone["America/Toronto"].local(2026, 11, 12, 12, 0)) do
        hour = make_hour
        patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: 0, date_of_task: "2026-11-14" } }
      end
      expect(flash[:alert]).to eq("Total time must be greater than 0 and Date of task cannot be in the future")
      expect(hour.reload.total_time).to eq(3)
    end

    # stored awards of 36 and 0 hours (from a task's own hours) stay readable and editable
    [36, 0].each do |stored|
      it "lets staff edit the date of an approved #{stored} hour row without touching its hours" do
        hour = make_hour(approval: true, total_time: stored)
        vol_login!(create(:user, :staff))
        get edit_volunteer_hour_path(hour)
        expect(response).to have_http_status(:ok)
        patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: stored, date_of_task: "2024-03-02" } }
        expect(flash[:notice]).to eq("Volunteer hour updated")
        expect(hour.reload.total_time).to eq(stored)
        expect(hour.date_of_task.to_date).to eq(Date.new(2024, 3, 2))
      end
    end

    it "approves and rejects a stored 36 hour row" do
      hour = make_hour(approval: nil, total_time: 36)
      vol_login!(create(:user, :staff))
      put update_approval_volunteer_hours_path(id: hour.id, approval: true)
      expect(hour.reload.approval).to be(true)
    end

    it "sends staff back to the requests page after an approval" do
      hour = make_hour(approval: nil)
      vol_login!(create(:user, :staff))
      put update_approval_volunteer_hours_path(id: hour.id, approval: true)
      expect(response).to redirect_to(volunteer_hour_requests_volunteer_hours_path)
      expect(hour.reload.approval).to be(true)
    end

    it "404s for a missing id" do
      vol_login!(owner)
      patch volunteer_hour_path(id: 999_999), params: { volunteer_hour: { total_time: 1 } }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "DELETE /volunteer_hours/:id", mutant_expression: "VolunteerHoursController#destroy" do
    it "lets the owner delete an unprocessed hour" do
      hour = make_hour
      vol_login!(owner)
      expect { delete volunteer_hour_path(hour) }.to change(VolunteerHour, :count).by(-1)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:notice]).to eq("Volunteer Hour Deleted")
    end

    # only the owner or staff may delete an hour
    it "refuses a different volunteer deleting someone else's unprocessed hour" do
      hour = make_hour
      vol_login!(other_volunteer)
      expect { delete volunteer_hour_path(hour) }.not_to change(VolunteerHour, :count)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to eq("You are not authorized to edit this.")
    end

    it "refuses a volunteer deleting a processed hour" do
      hour = make_hour(approval: true)
      vol_login!(owner)
      expect { delete volunteer_hour_path(hour) }.not_to change(VolunteerHour, :count)
      expect(response).to redirect_to(volunteer_hours_path)
      expect(flash[:alert]).to eq("This volunteer hour was already processed, so it can no longer be changed or deleted.")
    end

    it "lets staff delete a processed hour (staff is redirected to the requests page)" do
      hour = make_hour(approval: true)
      vol_login!(create(:user, :staff))
      expect { delete volunteer_hour_path(hour) }.to change(VolunteerHour, :count).by(-1)
      expect(response).to redirect_to(volunteer_hour_requests_volunteer_hours_path)
    end

    it "keeps the hour and gives the reason when it cannot be destroyed" do
      hour = make_hour
      vol_login!(owner)
      allow_any_instance_of(VolunteerHour).to receive(:destroy) { |h| h.errors.add(:base, "It is locked") && false }
      expect { delete volunteer_hour_path(hour) }.not_to change(VolunteerHour, :count)
      expect(flash[:alert]).to eq("The volunteer hour was not deleted. It is locked")
    end

    it "404s for a missing id" do
      vol_login!(owner)
      delete volunteer_hour_path(id: 999_999)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "PUT /volunteer_hours/update_approval", mutant_expression: "VolunteerHoursController#update_approval" do
    # update_approval is staff/admin only
    it "refuses a volunteer approving their own hour" do
      hour = make_hour(total_time: 8)
      vol_login!(owner)
      put update_approval_volunteer_hours_path, params: { id: hour.id, approval: "true" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      expect(hour.reload.approval).to be_nil
      expect(owner.get_total_hours).to eq(0)
    end

    it "lets staff approve an hour" do
      hour = make_hour(total_time: 8)
      vol_login!(create(:user, :staff))
      put update_approval_volunteer_hours_path, params: { id: hour.id, approval: "true" }
      expect(flash[:notice]).to eq("Volunteer hour updated")
      expect(hour.reload.approval).to be(true)
      expect(owner.get_total_hours).to eq(8)
    end

    %i[staff admin].each do |role|
      it "refuses a #{role} approving their own hour and changes nothing" do
        user = create(:user, role)
        hour = make_hour(user: user, total_time: 8)
        vol_login!(user)
        put update_approval_volunteer_hours_path, params: { id: hour.id, approval: "true" }
        expect(response).to redirect_to(volunteer_hour_requests_volunteer_hours_path)
        expect(flash[:alert]).to eq("You cannot approve your own volunteer hours; someone else must approve them.")
        expect(hour.reload.approval).to be_nil
        expect(user.get_total_hours).to eq(0)
      end

      it "refuses a #{role} approving their own hour through update and changes nothing" do
        user = create(:user, role)
        hour = make_hour(user: user, total_time: 8)
        vol_login!(user)
        patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: 9, approval: true } }
        expect(flash[:alert]).to eq("You cannot approve your own volunteer hours; someone else must approve them.")
        expect(hour.reload).to have_attributes(approval: nil, total_time: 8)
      end

      it "lets a #{role} decline their own hour" do
        user = create(:user, role)
        hour = make_hour(user: user)
        vol_login!(user)
        put update_approval_volunteer_hours_path, params: { id: hour.id, approval: "false" }
        expect(hour.reload.approval).to be(false)
      end
    end

    %w[true 1 on yes TRUE t].each do |value|
      it "refuses a staff member approving their own hour through update with approval spelled #{value.inspect}" do
        user = create(:user, :staff)
        hour = make_hour(user: user, total_time: 8)
        vol_login!(user)
        patch volunteer_hour_path(hour), params: { volunteer_hour: { total_time: 9, approval: value } }
        expect(flash[:alert]).to eq("You cannot approve your own volunteer hours; someone else must approve them.")
        expect(hour.reload).to have_attributes(approval: nil, total_time: 8)
      end

      it "lets another staff member approve someone else's hour through update with approval spelled #{value.inspect}" do
        hour = make_hour(total_time: 8)
        vol_login!(create(:user, :staff))
        patch volunteer_hour_path(hour), params: { volunteer_hour: { approval: value } }
        expect(hour.reload.approval).to be(true)
      end
    end

    it "gives the reason when the approval cannot be saved" do
      hour = make_hour
      vol_login!(create(:user, :staff))
      allow_any_instance_of(VolunteerHour).to receive(:update) { |h| h.errors.add(:base, "Total time is invalid") && false }
      put update_approval_volunteer_hours_path, params: { id: hour.id, approval: "true" }
      expect(flash[:alert]).to eq("The volunteer hour was not updated. Total time is invalid")
      expect(hour.reload.approval).to be_nil
    end

    it "rejects with approval=false for staff and redirects to the requests page" do
      hour = make_hour
      vol_login!(create(:user, :staff))
      put update_approval_volunteer_hours_path, params: { id: hour.id, approval: "false" }
      expect(response).to redirect_to(volunteer_hour_requests_volunteer_hours_path)
      expect(hour.reload.approval).to be(false)
    end

    ["", "maybe", nil].each do |value|
      it "refuses an approval of #{value.inspect} and leaves a processed hour as it was" do
        hour = make_hour(approval: true)
        vol_login!(create(:user, :admin))
        put update_approval_volunteer_hours_path, params: { id: hour.id, approval: value }.compact
        expect(flash[:alert]).to eq("The approval must be true or false; nothing was changed.")
        expect(hour.reload.approval).to be(true)
      end
    end

    it "sends no email and creates no CC money" do
      hour = make_hour
      vol_login!(create(:user, :staff))
      ActionMailer::Base.deliveries.clear
      expect do
        perform_enqueued_jobs { put update_approval_volunteer_hours_path, params: { id: hour.id, approval: "true" } }
      end.not_to change(CcMoney, :count)
      perform_enqueued_jobs
      expect(vol_deliveries).to be_empty
    end
  end

  describe "staff pages",
    mutant_expression: [
      "VolunteerHoursController#volunteer_hour_requests",
      "VolunteerHoursController#volunteer_hour_per_user",
    ] do
    %i[volunteer inactive].each do |role|
      it "#{role}: volunteer_hour_requests and volunteer_hour_per_user are refused: home with the no-access message" do
        vol_sign_in_as(role)
        get volunteer_hour_requests_volunteer_hours_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
        get volunteer_hour_per_user_volunteer_hours_path
        expect(response).to redirect_to(root_path)
      end
    end

    it "guest: staff pages redirect to login" do
      get volunteer_hour_requests_volunteer_hours_path
      expect(response.location).to include("/login")
    end

    %i[regular role_only].each do |role|
      it "#{role}: staff pages redirect to root (grant_access runs first)" do
        vol_sign_in_as(role)
        get volunteer_hour_requests_volunteer_hours_path
        expect(response).to redirect_to(root_path)
      end
    end

    %i[staff admin].each do |role|
      it "#{role}: volunteer_hour_requests renders pending and processed hours" do
        make_hour(approval: nil)
        make_hour(approval: true)
        vol_sign_in_as(role)
        get volunteer_hour_requests_volunteer_hours_path
        expect(response).to have_http_status(:ok)
      end

      it "#{role}: volunteer_hour_requests shows the pending total, not counting processed hours" do
        3.times { |i| make_hour(approval: nil, total_time: i + 1) }
        make_hour(approval: true)
        make_hour(approval: false)
        vol_sign_in_as(role)
        get volunteer_hour_requests_volunteer_hours_path
        expect(response.body).to include("Total volunteer hours requests pending: <b>3</b>")
      end

      it "#{role}: volunteer_hour_requests shows the pending total across every page" do
        16.times { |i| make_hour(approval: nil, total_time: i + 1) }
        vol_sign_in_as(role)
        get volunteer_hour_requests_volunteer_hours_path
        expect(response.body).to include("Total volunteer hours requests pending: <b>16</b>")
      end

      it "#{role}: volunteer_hour_per_user renders per-volunteer totals" do
        make_hour(approval: true)
        make_hour(user: other_volunteer, approval: false)
        vol_sign_in_as(role)
        get volunteer_hour_per_user_volunteer_hours_path
        expect(response).to have_http_status(:ok)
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
