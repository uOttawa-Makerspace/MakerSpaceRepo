# frozen_string_literal: true

require "rails_helper"

# GET /admin/users/:user_id/inspection: the read-only page that shows an admin everything a member's access depends
# on. Only admins open it; it changes nothing.
RSpec.describe "Admin::Users::Inspections",
  type: :request,
  mutant_expression: "Admin::Users::InspectionsController*" do
  include ActiveSupport::Testing::TimeHelpers
  include JobOrderSpecHelpers

  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user, name: "Inspected Member", locale: "fr") }
  let(:space) { create(:space, name: "Makerspace Room") }

  before do
    block_external_http!
    travel_to Time.zone.local(2026, 3, 10, 12, 0, 0)
    seed_job_statuses!
  end

  def login!(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
  end

  def section(id)
    Nokogiri::HTML(response.body).at_css("##{id}").text.squish
  end

  describe "who may open it" do
    it "sends a guest to sign in" do
      get admin_user_inspection_path(member)
      expect_admin_area_bounce(guest: true)
    end

    it "refuses a regular user" do
      login!(create(:user, :regular_user))
      get admin_user_inspection_path(member)
      expect_admin_area_bounce(guest: false)
    end

    it "refuses staff" do
      login!(create(:user, :staff))
      get admin_user_inspection_path(member)
      expect_admin_area_bounce(guest: false)
    end

    it "refuses the member looking at their own page" do
      login!(member)
      get admin_user_inspection_path(member)
      expect(response).to redirect_to("/")
      expect(flash[:alert]).to eq(I18n.t("errors.generic.no_access", locale: :fr))
    end

    it "answers not found for an account that does not exist" do
      login!(admin)
      get admin_user_inspection_path(user_id: 0)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "an admin" do
    before { login!(admin) }

    it "sees an active account that can sign in, with its role, language and dates" do
      member.update_columns(last_seen_at: Time.zone.local(2026, 3, 9, 8, 30, 0))
      get admin_user_inspection_path(member)

      expect(response).to have_http_status(:ok)
      account = section("inspection-account")
      expect(account).to include("Can sign in", "Regular user", "fr", "No card linked", "Not allowed to book",
                                 "March 09, 2026 08:30:00")
      expect(account).not_to include("Deactivated on")
    end

    it "sees a pending booking access request and an admin's stored role" do
      member.request_booking_access(comments: "I need the room", identity: "GNG")
      get admin_user_inspection_path(member)
      expect(section("inspection-account")).to include("Request waiting for an answer")

      get admin_user_inspection_path(admin)
      expect(section("inspection-account")).to include("Admin")
    end

    it "sees why a deactivated account cannot sign in" do
      member.deactivate!
      get admin_user_inspection_path(member)

      account = section("inspection-account")
      expect(account).to include("Cannot sign in", "The account is deactivated.", "Deactivated on March 10, 2026")
    end

    it "sees a deleted account, which cannot sign in" do
      member.update_columns(deleted: true)
      get admin_user_inspection_path(member)

      expect(response).to have_http_status(:ok)
      expect(section("inspection-account")).to include("The account is deleted.")
    end

    it "sees an active and an upcoming membership, a pending checkout and the date coverage runs until" do
      tier = create(:membership_tier, title_en: "Semester Membership")
      create(:membership, user: member, membership_tier: tier, start_date: 10.days.ago, end_date: 20.days.from_now)
      create(:membership, user: member, membership_tier: tier, start_date: 20.days.from_now, end_date: 50.days.from_now)
      create(:membership, user: member, membership_tier: create(:membership_tier, title_en: "Open Checkout"),
                          status: "pending", start_date: nil, end_date: nil)
      get admin_user_inspection_path(member)

      memberships = section("inspection-memberships")
      expect(memberships).to include("Covered until April 29, 2026", "Active", "Upcoming", "Checkout open",
                                     "The latest 3 of 3 memberships and checkouts")
    end

    it "shows the latest ten memberships and says how many there are" do
      tier = create(:membership_tier)
      12.times do |i|
        create(:membership, user: member, membership_tier: tier, start_date: (i + 40).days.ago, end_date: (i + 10).days.ago)
      end
      get admin_user_inspection_path(member)

      expect(section("inspection-memberships")).to include("The latest 10 of 12 memberships and checkouts")
      expect(Nokogiri::HTML(response.body).css("#inspection-memberships tbody tr").size).to eq(10)
    end

    it "says when no membership covers the member" do
      get admin_user_inspection_path(member)
      expect(section("inspection-memberships")).to include("No active membership", "No memberships or checkouts.")
    end

    it "sees certifications with their level, programs, teams and spaces" do
      certification = create(:certification, user: member, level: "Intermediate")
      create(:certification, :inactive, user: member)
      create(:program, :volunteer_program, user: member)
      team = Team.create!(name: "Rocket Team")
      TeamMembership.create!(team: team, user: member, role: :lead)
      StaffSpace.create!(user: member, space: space)
      get admin_user_inspection_path(member)

      training = section("inspection-training")
      expect(training).to include("#{certification.training.localized_name}: Intermediate",
                                  "(March 10, 2026, by #{certification.trainer.name})",
                                  "1 certification was taken away", Program::VOLUNTEER, "Rocket Team (Lead)",
                                  "Staff in Makerspace Room")
    end

    it "sees the latest visits, the last visit in each space and recent card reader events, without card numbers" do
      create(:lab_session, user: member, space: space, sign_in_time: 2.hours.ago, sign_out_time: 1.hour.ago)
      create(:lab_session, user: member, space: space, sign_in_time: 30.minutes.ago, sign_out_time: 5.hours.from_now)
      TapBoxLog.create!(user: member, space: space, event_type: TapBoxLog::SIGN_IN, card_number: "CARD12345678",
                        message: "Inspected Member signed into Makerspace Room")
      get admin_user_inspection_path(member)

      activity = section("inspection-activity")
      expect(activity).to include("Makerspace Room: March 10, 2026 11:30:00", "Still signed in", "Sign in",
                                  "March 10, 2026 10:00:00", "Inspected Member signed into Makerspace Room")
      expect(response.body).not_to include("CARD12345678")
      expect(Nokogiri::HTML(response.body).css("#inspection-visits tbody tr").size).to eq(2)
    end

    it "shows at most ten visits and ten card reader events" do
      11.times do |i|
        create(:lab_session, user: member, space: space,
                             sign_in_time: (i + 2).hours.ago, sign_out_time: (i + 1).hours.ago)
        TapBoxLog.create!(user: member, event_type: TapBoxLog::CARD_TAP, message: "Card tapped on reader")
      end
      get admin_user_inspection_path(member)

      page = Nokogiri::HTML(response.body)
      expect(page.css("#inspection-visits tbody tr").size).to eq(10)
      expect(page.css("#inspection-taps tbody tr").size).to eq(10)
    end

    it "sees open job orders, pending bookings, lockers and undelivered help requests" do
      under_way = make_job_order!(owner: member, status_key: :being_processed)
      make_job_order!(owner: member, status_key: :picked_up)
      create(:sub_space_booking, user: member, sub_space: create(:sub_space, name: "Room 101"),
                                 start_time: 1.day.from_now, end_time: 1.day.from_now + 1.hour)
      create(:locker_rental, :active, rented_by: member, locker: create(:locker, specifier: "A12"))
      Help.create!(user: member, name: "Inspected Member", email: "member@example.com",
                   subject: "The printer is jammed", comments: "It stopped", source: Help::HELP_PAGE)
      get admin_user_inspection_path(member)

      open = section("inspection-open")
      expect(open).to include("##{under_way.id}: Currently being Processed", "Room 101, March 11, 2026 12:00:00",
                              "Locker A12: Active", "until April 09, 2026", "1 not sent to the team yet")
      expect(open.scan(/#\d+:/).size).to eq(1)
    end

    it "is linked from the admin user page" do
      get admin_user_path(member)
      expect(response.body).to include(admin_user_inspection_path(member))
    end

    it "runs the same number of queries however many rows each section has" do
      tier = create(:membership_tier)
      program_types = [Program::VOLUNTEER, Program::DEV_PROGRAM, Program::TEAMS]
      add_rows = lambda do
        create(:program, user: member, program_type: program_types.shift)
        create(:locker_rental, :active, rented_by: member)
        create(:membership, user: member, membership_tier: create(:membership_tier))
        create(:certification, user: member)
        create(:lab_session, user: member, space: create(:space), sign_in_time: 2.hours.ago, sign_out_time: 1.hour.ago)
        TapBoxLog.create!(user: member, space: create(:space), event_type: TapBoxLog::CARD_TAP,
                          message: "Card tapped on reader")
        make_job_order!(owner: member, status_key: :waiting_processed)
        create(:sub_space_booking, user: member, start_time: 1.day.from_now, end_time: 1.day.from_now + 1.hour)
        TeamMembership.create!(team: Team.create!(name: "Team #{SecureRandom.hex(2)}"), user: member)
      end
      create(:membership, user: member, membership_tier: tier)
      add_rows.call
      get admin_user_inspection_path(member)
      one = count_queries { get admin_user_inspection_path(member) }

      2.times { add_rows.call }
      get admin_user_inspection_path(member)
      three = count_queries { get admin_user_inspection_path(member) }

      page = Nokogiri::HTML(response.body)
      expect(page.css("#inspection-visits tbody tr").size).to eq(3)
      expect(page.css("#inspection-open a[href^='/locker_rentals/']").size).to eq(3)
      expect(page.at_css("#inspection-training").text).to include(Program::TEAMS)
      expect(three).to eq(one)
    end
  end
end
