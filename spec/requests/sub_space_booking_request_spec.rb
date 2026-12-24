# frozen_string_literal: true

require "rails_helper"

# Characterization spec for SubSpaceBookingController (HTTP contract).
#
# Pins CURRENT observable behavior in the devcontainer test env:
#  - real login POST (the shipped sign_in_via_session shim doesn't work for
#    type: :request — see spec/support/auth_helpers.rb + repositories.rb:3)
#  - each example creates the Pending/Approved/Declined rows the booking code
#    looks up by name.
#  - Raw wall-time storage: the column is `timestamp without time zone`. The
#    model string/DateTime-cast rounds by the TEST DB's default (UTC), while
#    the controller creates bookings with raw string params. Values are
#    pinned via raw SQL (::text) to avoid TZ re-normalization.
#  - Current behaviour is pinned as it is (see doc/architecture.md §5.3.1 plan).

RSpec.describe "Sub Space Bookings (HTTP contract)",
  :booking_clock,
  type: :request,
  mutant_expression: "SubSpaceBookingController*" do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    @declined_status = create(:booking_status, :rejected)
  end

  # ---------------------------------------------------------------- helpers

  # Real login (sessions_controller#authenticate). Rate limiting uses the
  # default :null_store in tests, so logins are never throttled here.
  def log_in!(user)
    post login_authentication_path,
         params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  def status_name(booking)
    booking.reload.booking_status.name
  end

  # Raw wall clock stored in Postgres for `timestamp without time zone`.
  # DateTime.parse(...).change(offset: 0) → the literal wall hits the DB
  # unchanged (offset 0 == UTC), so factory-built rows store the literal.
  def raw_utc_wall(booking, column = "start_time")
    ActiveRecord::Base.connection.select_value(
      "SELECT #{column}::text FROM sub_space_bookings WHERE id = #{booking.id}"
    )
  end

  # Booking factory creates a Pending booking; give it the wanted status.
  def set_booking_status!(booking, status_row)
    booking.change_status!(status_row)
    booking
  end

  # ------------------------------------------------------- auth gate matrix

  describe "auth gates",
    mutant_expression: [
      "SubSpaceBookingController#index",
      "SubSpaceBookingController#bookings",
      "SubSpaceBookingController#users",
      "SubSpaceBookingController#create",
      "SubSpaceBookingController#request_access",
    ] do
    it "bounces guests to the login page on index" do
      get sub_space_booking_index_path
      expect(response).to redirect_to(login_path)
      expect(flash[:alert]).to eq("You must be logged in to view this page.")
    end

    it "bounces guests on the bookings feed" do
      get bookings_sub_space_booking_index_path, params: { room: "1" }
      expect(response).to redirect_to(login_path)
      expect(flash[:alert]).to eq("You must be logged in to view this page.")
    end

    it "bounces guests on the admin-ish endpoints (users)" do
      # the user_account gate now tests signed_in? (guests are a
      # blank User.new, never nil), so guests are sent to login before the
      # staff gate is reached.
      get users_sub_space_booking_index_path
      expect(response).to redirect_to(login_path)
      expect(flash[:alert]).to eq("You must be logged in to view this page.")
    end

    it "bounces guests hitting create to login" do
      post sub_space_booking_index_path, params: { sub_space_booking: { name: "x" } }
      expect(response).to redirect_to(login_path)
      expect(flash[:alert]).to eq("You must be logged in to view this page.")
      expect(SubSpaceBooking.where(name: "x")).to be_empty
    end

    it "lets an unapproved user VIEW the index page but not create" do
      # user_approved only gates #create — an unapproved user sees the
      # index with the "Request Booking Access" panel instead of the tabs.
      user = create(:user, :regular_user, booking_approval: false)
      log_in!(user)

      get sub_space_booking_index_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Request Booking Access")
      expect(response.body).not_to include("Book Room")

      subspace = create(:sub_space)
      post sub_space_booking_index_path, params: { sub_space_booking: {
        sub_space_id: subspace.id, start_time: "2027-03-03 10:00",
        end_time: "2027-03-03 11:00", name: "N", description: "D"
      } }
      expect(flash[:alert])
        .to eq("You must be approved to book to view this page.")
      expect(SubSpaceBooking.where(name: "N")).to be_empty
    end

    it "lets an unapproved user still hit the bookings feed + request access" do
      user = create(:user, :regular_user, booking_approval: false)
      log_in!(user)

      get bookings_sub_space_booking_index_path, params: { room: "x" }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])

      put request_access_sub_space_booking_index_path,
          params: { comments: "reason", identity: "Other" }
      expect(flash[:notice]).to eq("Access request submitted successfully.")
    end
  end

  # -------------------------------------------------------- create (JSON)

  describe "POST create (json)", mutant_expression: "SubSpaceBookingController#create" do
    let(:user) { create(:user, :regular_user, booking_approval: true) }
    let(:space) { create(:space) }
    let(:subspace) { create(:sub_space, space: space) }

    before { log_in!(user) }

    def json_create(extra = {})
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: subspace.id, start_time: "2027-03-03 10:00",
             end_time: "2027-03-03 11:00", name: "Fresh", description: "Desc"
           }.merge(extra) }
    end

    it "returns 204 with an empty body and persists an auto-approved booking" do
      json_create
      expect(response.status).to eq(204)
      expect(response.body).to eq("")
      booking = SubSpaceBooking.find_by!(name: "Fresh")
      expect(booking.description).to eq("Desc")
      expect(booking.sub_space_id).to eq(subspace.id)
      expect(booking.blocking).to be(false)
      expect(raw_utc_wall(booking)).to eq("2027-03-03 15:00:00")
      expect(raw_utc_wall(booking, "end_time")).to eq("2027-03-03 16:00:00")
      expect(status_name(booking)).to eq("Approved")
      expect(booking.user_id).to eq(user.id)
      expect(booking.public).to be(false) # subspace default_public default
      expect(booking.approved_at).to be_nil # only admin bookings are stamped
      expect(booking.approved_by_id).to be_nil
    end

    it "marks pending subspace bookings as Pending and emails the space managers", :perform_jobs do
      staffed_space = create(:space, :with_space_managers)
      ActionMailer::Base.deliveries.clear
      req = create(:sub_space, space: staffed_space, approval_required: true,
                               max_automatic_approval_hour: nil)
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: req.id, start_time: "2027-03-03 10:00",
             end_time: "2027-03-03 11:00", name: "N", description: "D"
           } }
      expect(response.status).to eq(204)
      expect(SubSpaceBooking.find_by(name: "N")
              .booking_status.name).to eq("Pending")
      expect(ActionMailer::Base.deliveries.size).to eq(1)
      mail = ActionMailer::Base.deliveries.last
      expect(mail.subject).to eq("Booking needs approval")
      expect(mail.to).to match_array(staffed_space.space_managers.map(&:email))
    end

    it "requires name/description/start/end with the app's i18n full messages" do
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: { sub_space_id: subspace.id } }
      expect(response.status).to eq(422)
      expect(response.parsed_body).to eq(
        "errors" => [
          "Name This field is required.",
          "Description This field is required.",
          "Start time This field is required.",
          "End time This field is required."
        ]
      )
    end

    it "rejects end_time <= start_time" do
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: subspace.id, start_time: "2027-03-03 10:00",
             end_time: "2027-03-03 10:00", name: "N", description: "D"
           } }
      expect(response.status).to eq(422)
      expect(response.parsed_body)
        .to eq("errors" => ["End time must be after the start time."])
    end

    it "needs a real sub space" do
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             start_time: "2027-03-03 10:00", end_time: "2027-03-03 11:00",
             name: "N", description: "D"
           } }
      expect(response.status).to eq(422)
      expect(response.parsed_body)
        .to eq("errors" => ["Sub space must exist"])
    end

    it "rejects a non-admin booking longer than maximum_booking_duration" do
      capped = create(:sub_space, space: space, maximum_booking_duration: 4)
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: capped.id, start_time: "2027-03-03 10:00",
             end_time: "2027-03-03 15:00", name: "TooLong", description: "D"
           } }
      expect(response.status).to eq(422)
      expect(response.parsed_body).to eq(
        "errors" =>
          ["DurationHour You cannot book #{capped.name} for more than 4 hours."]
      )
      expect(SubSpaceBooking.where(name: "TooLong")).to be_empty
    end

    it "refuses a booking longer than maximum_booking_duration in French" do
      capped = create(:sub_space, space: space, maximum_booking_duration: 4)
      post sub_space_booking_index_path(locale: "fr"), as: :json,
           params: { sub_space_booking: {
             sub_space_id: capped.id, start_time: "2027-03-03 10:00",
             end_time: "2027-03-03 15:00", name: "TooLong", description: "D"
           } }
      expect(response.status).to eq(422)
      expect(response.parsed_body).to eq(
        "errors" =>
          ["DurationHour Vous ne pouvez pas réserver #{capped.name} pour plus de 4 heures."]
      )
    end

    it "refuses a booking over maximum_booking_hours_per_week in French" do
      travel_to(Time.zone.local(2027, 3, 10, 12, 0)) do
        log_in!(user)
        capped = create(:sub_space, space: space, maximum_booking_hours_per_week: 2)
        existing = 4.hours.ago.to_datetime
        create(:sub_space_booking, sub_space: capped, user: user,
               name: "Earlier", start_time: existing, end_time: existing + 4.hours)
        post sub_space_booking_index_path(locale: "fr"), as: :json,
             params: { sub_space_booking: {
               sub_space_id: capped.id, start_time: "2027-03-10 13:00",
               end_time: "2027-03-10 14:00", name: "OverWeek", description: "D"
             } }
        expect(response.status).to eq(422)
        expect(response.parsed_body).to eq(
          "errors" =>
            ["DurationWeek Vous ne pouvez pas réserver #{capped.name} pour plus de 2 heures par semaine."]
        )
        expect(SubSpaceBooking.where(name: "OverWeek")).to be_empty
      end
    end

    it "lets an admin book longer than maximum_booking_duration" do
      capped = create(:sub_space, space: space, maximum_booking_duration: 4)
      admin = create(:user, :admin, booking_approval: true)
      log_in!(admin)
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: capped.id, start_time: "2027-03-03 10:00",
             end_time: "2027-03-03 15:00", name: "AdminLong", description: "D"
           } }
      expect(response.status).to eq(204)
      expect(SubSpaceBooking.find_by!(name: "AdminLong").sub_space_id)
        .to eq(capped.id)
    end

    # (sub_space_booking_controller.rb:391): the weekly quota
    # computes `existing_total - new_duration` (total_duration starts at
    # `- duration` and the new booking is included in the user_bookings
    # window), so the cap only bites when existing > cap + new.
    # Pinned to a fixed Wednesday midday (Eastern) so the controller's
    # server-zone `DateTime.now.beginning_of_week` window always contains both
    # bookings, whatever time the suite runs. The login happens inside the
    # travel block because the session expires 72h after sign-in.
    it "applies the backwards weekly-quota computation" do
      travel_to(Time.zone.local(2027, 3, 10, 12, 0)) do
        log_in!(user)
        capped = create(:sub_space, space: space,
                                    maximum_booking_hours_per_week: 2)
        existing = 4.hours.ago.to_datetime
        create(:sub_space_booking, sub_space: capped, user: user,
               name: "Earlier", start_time: existing, end_time: existing + 4.hours)
        post sub_space_booking_index_path, as: :json,
             params: { sub_space_booking: {
               sub_space_id: capped.id,
               start_time: "2027-03-10 13:00",
               end_time: "2027-03-10 14:00",
               name: "OverWeek", description: "D"
             } }
        expect(response.status).to eq(422)
        expect(response.parsed_body).to eq(
          "errors" =>
            ["DurationWeek You cannot book #{capped.name} for more than 2 hours per week."]
        )
        expect(SubSpaceBooking.where(name: "OverWeek")).to be_empty
        expect(SubSpaceBooking.where(user_id: user.id).pluck(:name))
          .to eq(["Earlier"])
      end
    end

    it "stores string params shifted to the Eastern DST offset in UTC" do
      # Controller create parses the string in the app zone (March →
      # EST = -05:00 → UTC 15:00). the overlap check uses
      # those same zoned instants. Factory rows with offset-0 DateTimes store the
      # literal. Probe5/probe6 verified both directions (Mar: +5, Jul: +4).
      json_create
      booking = SubSpaceBooking.find_by!(name: "Fresh")
      expect(raw_utc_wall(booking)).to eq("2027-03-03 15:00:00")
    end

    context "blocking" do
      it "rejects a non-admin JSON-boolean blocking request with a 403 JSON error and books nothing" do
        # the permission check casts the param (boolean or
        # string) and returns, so no row is created. Retro of A3: a JSON
        # request now gets the endpoint's JSON error shape, not a 302.
        json_create(blocking: true)
        expect(response.status).to eq(403)
        expect(response.parsed_body)
          .to eq("errors" => ["You do not have permission to block a space."])
        expect(flash[:alert]).to be_nil
        expect(SubSpaceBooking.where(name: "Fresh")).to be_empty
      end

      it "rejects a non-admin blocking request sent as the string 'true' (or '1') and books nothing" do
        # HTML form strings go through the same permission check.
        %w[true 1].each do |value|
          json_create(blocking: value)
          expect(response.status).to eq(403)
          expect(response.parsed_body)
            .to eq("errors" => ["You do not have permission to block a space."])
        end
        expect(SubSpaceBooking.where(name: "Fresh")).to be_empty
      end

      it "keeps the HTML redirect with a flash for a non-admin blocking request" do
        post sub_space_booking_index_path,
             params: { sub_space_booking: {
               sub_space_id: subspace.id, start_time: "2027-03-03 10:00",
               end_time: "2027-03-03 11:00", name: "Fresh", description: "Desc",
               blocking: "true"
             } }
        expect(response).to redirect_to(sub_space_booking_index_path)
        expect(flash[:alert]).to eq("You do not have permission to block a space.")
        expect(SubSpaceBooking.where(name: "Fresh")).to be_empty
      end

      it "still books a non-admin request whose blocking is false" do
        [false, "false"].each do |value|
          json_create(blocking: value, name: "Fresh#{value}")
          expect(response.status).to eq(204)
          expect(SubSpaceBooking.find_by!(name: "Fresh#{value}").blocking).to be(false)
        end
      end

      it "admin JSON boolean blocking is created" do
        admin = create(:user, :admin, booking_approval: true)
        log_in!(admin)
        post sub_space_booking_index_path, as: :json,
             params: { sub_space_booking: {
               sub_space_id: subspace.id, start_time: "2027-03-03 10:00",
               end_time: "2027-03-03 12:00", name: "Block", description: "D",
               blocking: true
             } }
        expect(response.status).to eq(204)
        booking = SubSpaceBooking.find_by!(name: "Block")
        expect(booking.blocking).to be(true)
        expect(status_name(booking)).to eq("Approved")
      end

      it "lets an admin send blocking as the string 'true' over an existing block without a conflict" do
        # admin blocks skip the overlap check (user decision
        # 2026-10-25, admins may block over existing bookings without warning).
        create(:sub_space_booking, sub_space: subspace, user: user,
                                   start_time: DateTime.parse("2027-03-03 09:00"),
                                   end_time: DateTime.parse("2027-03-03 12:00"),
                                   name: "Taker", blocking: true)
        log_in!(create(:user, :admin, booking_approval: true))
        json_create(blocking: "true")
        expect(response.status).to eq(204)
        expect(SubSpaceBooking.find_by!(name: "Fresh").blocking).to be(true)
      end

      it "skips the overlap check for an admin JSON boolean true or '1' alike" do
        # book() casts blocking the same way
        # create does, so every truthy spelling skips the check.
        create(:sub_space_booking, sub_space: subspace, user: user,
                                   start_time: DateTime.parse("2027-03-03 09:00"),
                                   end_time: DateTime.parse("2027-03-03 12:00"),
                                   name: "Taker", blocking: true)
        log_in!(create(:user, :admin, booking_approval: true))
        [true, "1"].each_with_index do |value, i|
          json_create(blocking: value, name: "Over#{i}")
          expect(response.status).to eq(204)
          expect(SubSpaceBooking.find_by!(name: "Over#{i}").blocking).to be(true)
        end
      end

      it "books nothing and reports TimeSlot when a blocking row overlaps" do
        # the overlap check compares the zoned instants the model
        # stores, so a block at 09:00-12:00 Toronto catches a 10:00 booking.
        set_booking_status!(
          create(:sub_space_booking, sub_space: subspace, user: user,
                                     start_time: Time.zone.parse("2027-03-03 09:00"),
                                     end_time: Time.zone.parse("2027-03-03 12:00"),
                                     name: "Taker", blocking: true),
          @approved_status
        )
        json_create
        expect(response.status).to eq(422)
        expect(response.parsed_body).to eq(
          "errors" => ["TimeSlot This time slot is already booked."]
        )
        expect(SubSpaceBooking.where(name: "Fresh")).to be_empty
        expect(SubSpaceBooking.exists?(name: "Taker")).to be(true)
      end

      # The code before the message stays as is: the booking page splits it off.
      it "words the taken slot in French and keeps the TimeSlot code" do
        create(:sub_space_booking, sub_space: subspace, user: user,
                                   start_time: Time.zone.parse("2027-03-03 09:00"),
                                   end_time: Time.zone.parse("2027-03-03 12:00"),
                                   name: "Taker", blocking: true)
        post sub_space_booking_index_path(locale: "fr"), as: :json,
             params: { sub_space_booking: {
               sub_space_id: subspace.id, start_time: "2027-03-03 10:00",
               end_time: "2027-03-03 11:00", name: "Fresh", description: "Desc"
             } }
        expect(response.status).to eq(422)
        expect(response.parsed_body).to eq("errors" => ["TimeSlot Cette plage horaire est déjà réservée."])
        expect(SubSpaceBooking.where(name: "Fresh")).to be_empty
      end

      # Both bookings are compared as the zoned
      # instants they are stored as, so they collide.
      it "catches an overlap between two controller-created bookings" do
        admin = create(:user, :admin, booking_approval: true)
        log_in!(admin)
        post sub_space_booking_index_path, as: :json,
             params: { sub_space_booking: {
               sub_space_id: subspace.id, start_time: "2027-03-03 10:00",
               end_time: "2027-03-03 12:00", name: "Blk", description: "D",
               blocking: true
             } }
        expect(response.status).to eq(204)
        post sub_space_booking_index_path, as: :json,
             params: { sub_space_booking: {
               sub_space_id: subspace.id, start_time: "2027-03-03 11:00",
               end_time: "2027-03-03 12:00", name: "Sneak", description: "D"
             } }
        expect(response.status).to eq(422)
        expect(response.parsed_body).to eq("errors" => ["TimeSlot This time slot is already booked."])
        expect(SubSpaceBooking.exists?(name: "Sneak")).to be(false)
      end
    end
  end

  # ------------------------------------------------------- recurring bookings

  describe "POST create recurring", mutant_expression: "SubSpaceBookingController#create" do
    let(:user) { create(:user, :regular_user, booking_approval: true) }
    let(:subspace) { create(:sub_space) }

    before { log_in!(user) }

    it "rejects recurring without end/frequency and names what is missing" do
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: subspace.id, start_time: "2027-02-03 10:00",
             end_time: "2027-02-03 11:00", name: "R", description: "D",
             recurring: true
           } }
      expect(response.status).to eq(422)
      expect(response.parsed_body)
        .to eq("errors" => ["Recurring #{I18n.t("errors.bookings.recurring_invalid")}"])
    end

    it "names the missing repeat details in French too, and as an alert for an HTML request" do
      post sub_space_booking_index_path(locale: "fr"), as: :json, headers: { "Accept" => "text/html" },
           params: { sub_space_booking: {
             sub_space_id: subspace.id, start_time: "2027-02-03 10:00",
             end_time: "2027-02-03 11:00", name: "R", description: "D",
             recurring: true
           } }
      expect(flash[:alert]).to eq(I18n.t("errors.bookings.recurring_invalid", locale: :fr))
      expect(flash[:alert]).to include("fréquence")
    end

    it "creates a weekly series; recurring_end is date-INCLUSIVE (loop-while < start)" do
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: subspace.id, start_time: "2027-02-03 10:00",
             end_time: "2027-02-03 11:00", name: "Weekly", description: "D",
             recurring: true, recurring_frequency: "weekly",
             recurring_end: "2027-02-17"
           } }
      expect(response.status).to eq(204)
      walls = SubSpaceBooking.where(name: "Weekly").order(:start_time)
                             .map { |b| raw_utc_wall(b)[0..9] }
      expect(walls).to eq(
        ["2027-02-03", "2027-02-10", "2027-02-17"]
      )
      expect(SubSpaceBooking.where(name: "Weekly").select { |b| b.recurring_booking_id.present? }.size)
        .to eq(3)
    end

    # each occurrence is the n-th month after the first, clamped to the month end
    it "monthly series clamps short months and returns to the 31st (Jan 31, Feb 28, Mar 31 ...)" do
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: subspace.id, start_time: "2027-01-31 10:00",
             end_time: "2027-01-31 11:00", name: "Monthly", description: "D",
             recurring: true, recurring_frequency: "monthly",
             recurring_end: "2027-06-28"
           } }
      expect(response.status).to eq(204)
      walls = SubSpaceBooking.where(name: "Monthly").order(:start_time)
                             .map { |b| raw_utc_wall(b)[0..9] }
      expect(walls).to eq(
        ["2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30",
         "2027-05-31"]
      )
    end

    it "recurring_end == start date creates exactly one booking" do
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: subspace.id, start_time: "2027-01-31 10:00",
             end_time: "2027-01-31 11:00", name: "OneOnly", description: "D",
             recurring: true, recurring_frequency: "monthly",
             recurring_end: "2027-01-31"
           } }
      expect(response.status).to eq(204)
      expect(SubSpaceBooking.where(name: "OneOnly").count).to eq(1)
    end

    # a refused occurrence refuses the series; the 422 says which dates and why.
    it "a mid-series conflict answers 422 with the failed date and saves nothing" do
      set_booking_status!(
        create(:sub_space_booking, sub_space: subspace, user: user,
               start_time: Time.zone.parse("2027-02-17 10:30"),
               end_time: Time.zone.parse("2027-02-17 11:30"),
               name: "Grabber", blocking: true),
        @approved_status
      )
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: subspace.id, start_time: "2027-02-03 10:00",
             end_time: "2027-02-03 11:00", name: "Weekly", description: "D",
             recurring: true, recurring_frequency: "weekly",
             recurring_end: "2027-02-17"
           } }
      expect(response.status).to eq(422)
      expect(response.parsed_body)
        .to eq("errors" => ["TimeSlot This time slot is already booked."], "failed" => ["2027-02-17"],
               "summary" => "The series was not created, so nothing was booked. Not booked: " \
                       "2027-02-17 (This time slot is already booked.).")
      expect(SubSpaceBooking.where(name: "Weekly")).to be_empty
    end

    # the series renders once, so two
    # conflicts answer 422 with the first failure instead of a 500
    # DoubleRenderError.
    # nothing of the series is saved.
    it "two mid-series conflicts answer one 422 naming both dates, saving nothing" do
      set_booking_status!(
        create(:sub_space_booking, sub_space: subspace, user: user,
               start_time: Time.zone.parse("2027-02-10 10:30"),
               end_time: Time.zone.parse("2027-02-10 11:30"),
               name: "Grabber1", blocking: true),
        @approved_status
      )
      set_booking_status!(
        create(:sub_space_booking, sub_space: subspace, user: user,
               start_time: Time.zone.parse("2027-02-17 10:30"),
               end_time: Time.zone.parse("2027-02-17 11:30"),
               name: "Grabber2", blocking: true),
        @approved_status
      )
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: subspace.id, start_time: "2027-02-03 10:00",
             end_time: "2027-02-03 11:00", name: "Weekly", description: "D",
             recurring: true, recurring_frequency: "weekly",
             recurring_end: "2027-02-17"
           } }
      expect(response.status).to eq(422)
      expect(response.parsed_body)
        .to eq("errors" => ["TimeSlot This time slot is already booked."],
             "failed" => %w[2027-02-10 2027-02-17],
             "summary" => "The series was not created, so nothing was booked. Not booked: " \
                          "2027-02-10 (This time slot is already booked.), " \
                          "2027-02-17 (This time slot is already booked.).")
      expect(SubSpaceBooking.where(name: "Weekly")).to be_empty
    end
  end

  # ----------------------------------------------------------- bookings feed

  describe "GET bookings (calendar JSON contract)", mutant_expression: "SubSpaceBookingController#bookings" do
    let(:space) { create(:space) }
    let(:subspace) { create(:sub_space, space: space) }
    let(:viewer) { create(:user, :regular_user, booking_approval: true) }
    let(:admin_viewer) { create(:user, :admin, booking_approval: true) }
    let(:owner) { create(:user, :regular_user, booking_approval: true) }

    # April 2027 → EDT (-04:00). Factory rows store the literal wall.
    def feed_booking(attrs = {})
      set_booking_status!(
        create(:sub_space_booking,
               { sub_space: subspace, user: owner,
                 start_time: DateTime.parse("2027-04-03 10:00"),
                 end_time: DateTime.parse("2027-04-03 11:00") }.merge(attrs)),
        @approved_status
      )
    end

    def feed(room: subspace.id, user: viewer)
      log_in!(user)
      get bookings_sub_space_booking_index_path, params: { room: room }
      expect(response).to have_http_status(:ok)
      response.parsed_body
    end

    it "renders the exact event shape with EDT millisecond+zone timestamps" do
      # round-trip: factory rows with offset-0 DateTimes store the
      # literal wall (10:00/11:00); the readback evaluates that wall as UTC
      # and re-formats it in the app's Eastern zone, so the feed shows
      # 06:00/07:00-04:00, NOT the values a user entered into the form.
      feed_booking(name: "Laser Safety", description: "Laser 101",
                   public: true)

      events = feed
      expect(events).to contain_exactly(
        "id" => "booking_#{SubSpaceBooking.find_by(name: 'Laser Safety').id}_#{subspace.id}",
        "title" => "Laser Safety - Laser 101",
        "start" => "2027-04-03T06:00:00.000-04:00",
        "end" => "2027-04-03T07:00:00.000-04:00",
        "color" => "#497979", # somebody else's confirmed booking
        "viewable" => false # a regular user cannot open booking details
      )
    end

    it "colors the viewer's own confirmed booking with your_confirmed" do
      feed_booking(
        name: "Mine", description: "D", public: false,
        user: viewer, start_time: DateTime.parse("2027-04-05 08:00"),
        end_time: DateTime.parse("2027-04-05 09:00")
      )
      events = feed(user: viewer)
      expect(events.first["title"]).to eq("Mine - D")
      expect(events.first["color"]).to eq("#49794b")
      expect(events.first["start"]).to eq("2027-04-05T04:00:00.000-04:00")
    end

    it "shows the owner their pending booking with (Pending) suffix + color" do
      booking = feed_booking(name: "Mine", description: "D", public: false,
                             user: viewer)
      set_booking_status!(booking, @pending_status)

      events = feed(user: viewer)
      expect(events.size).to eq(1)
      expect(events.first["title"]).to eq("Mine - D (Pending)")
      expect(events.first["color"]).to eq("#B5A500")
    end

    it "hides other users' private bookings behind the Space Booked title" do
      feed_booking(name: "Private", description: "hidden", public: false)
      other = feed
      expect(other.first["title"]).to eq("Space Booked")
      expect(other.first["color"]).to eq("#497979")
    end

    it "shows public bookings to everyone" do
      feed_booking(name: "Public", description: "open", public: true)
      events = feed
      expect(events.first["title"]).to eq("Public - open")
    end

    it "excludes declined bookings" do
      declined = feed_booking(name: "Gone", description: "D", public: true)
      set_booking_status!(declined, @declined_status)
      expect(feed).to be_empty
    end

    it "appends the owner name for admins viewing other users' pending bookings" do
      booking = feed_booking(name: "Oth", description: "D", public: false)
      set_booking_status!(booking, @pending_status)
      events = feed(user: admin_viewer)
      expect(events.first["title"])
        .to eq("Oth - D (Pending) - #{owner.name}")
      expect(events.first["color"]).to eq("#FFA500")
    end

    it "shows regular users someone else's private blocking booking as Space Blocked" do
      feed_booking(name: "Hold", description: "D", public: false,
                   blocking: true)
      events = feed
      expect(events.first["title"]).to eq("Space Blocked")
      # blocking titles keep the blocking color even for the viewer
      expect(events.first["color"]).to eq("#ABABABFF")
    end

    it "shows staff someone else's private blocking booking as Space Blocked" do
      feed_booking(name: "Hold", description: "D", public: false,
                   blocking: true)
      staff_viewer = create(:user, :staff, booking_approval: true)
      expect(feed(user: staff_viewer).first)
        .to include("title" => "Space Blocked", "color" => "#ABABABFF", "viewable" => true)
    end

    it "shows admins the name, description and owner of someone else's private blocking booking" do
      feed_booking(name: "Hold", description: "D", public: false,
                   blocking: true)
      expect(feed(user: admin_viewer).first)
        .to include("title" => "Hold - D - #{owner.name}", "color" => "#ABABABFF")
    end

    it "shows an admin their own private blocking booking without the owner name" do
      feed_booking(name: "Hold", description: "D", public: false,
                   blocking: true, user: admin_viewer)
      expect(feed(user: admin_viewer).first["title"]).to eq("Hold - D")
    end

    it "answers an empty list without a room param" do
      expect(feed(room: nil)).to be_empty
    end

    # A booking keeps blocking the room when it has no owner (a calendar import
    # from someone without an account) or when its owner's account was deleted.
    context "when the booking has no owner or a deleted owner" do
      let!(:ownerless) do
        feed_booking(name: "Imported", description: "D", public: false).tap do |booking|
          booking.update_columns(user_id: nil)
        end
      end
      let!(:orphaned) do
        feed_booking(name: "Left", description: "D", public: false,
                     start_time: DateTime.parse("2027-04-03 12:00"),
                     end_time: DateTime.parse("2027-04-03 13:00"))
      end

      before { owner.update_columns(deleted: true) }

      it "lists both to a regular viewer like any other booking" do
        expect(feed).to eq([
          { "id" => "booking_#{ownerless.id}_#{subspace.id}", "title" => "Space Booked",
            "start" => "2027-04-03T06:00:00.000-04:00", "end" => "2027-04-03T07:00:00.000-04:00",
            "color" => "#497979", "viewable" => false },
          { "id" => "booking_#{orphaned.id}_#{subspace.id}", "title" => "Space Booked",
            "start" => "2027-04-03T08:00:00.000-04:00", "end" => "2027-04-03T09:00:00.000-04:00",
            "color" => "#497979", "viewable" => false }
        ])
      end

      it "shows admins no owner for the ownerless one and the deleted account for the other" do
        live_owner = create(:user, :regular_user, booking_approval: true)
        feed_booking(name: "Live", description: "D", public: false, user: live_owner,
                     start_time: DateTime.parse("2027-04-03 14:00"), end_time: DateTime.parse("2027-04-03 15:00"))
        titles = feed(user: admin_viewer).map { |event| event["title"] }
        expect(titles).to eq(["Imported - D", "Left - D - #{owner.name} (deleted account)",
                              "Live - D - #{live_owner.name}"])
      end

      it "shows admins a blocking one with its details, no owner and the blocking colour" do
        ownerless.update_columns(blocking: true)
        event = feed(user: admin_viewer).first
        expect(event).to include("title" => "Imported - D", "color" => "#ABABABFF")
      end

      it "keeps the Space Blocked title for a blocking one shown to a regular viewer" do
        ownerless.update_columns(blocking: true)
        expect(feed.first).to include("title" => "Space Blocked", "color" => "#ABABABFF")
      end
    end
  end

  # ---------------------------------------------------------- edit + update

  describe "edit/update", mutant_expression: ["SubSpaceBookingController#edit", "SubSpaceBookingController#update"] do
    let(:space) { create(:space) }
    let(:subspace) { create(:sub_space, space: space) }
    let(:owner) { create(:user, :regular_user, booking_approval: true) }
    let(:other) { create(:user, :regular_user, booking_approval: true) }

    def owned_booking(status: nil, **attrs)
      set_booking_status!(
        create(:sub_space_booking, { sub_space: subspace, user: owner,
               start_time: DateTime.parse("2027-03-03 10:00"),
               end_time: DateTime.parse("2027-03-03 11:00") }.merge(attrs)),
        (status || @pending_status)
      )
    end

    # Routes use a custom :sub_space_booking_id member key (delete even has it
    # twice), so helpers need the explicit hash.
    def edit_path(booking_or_id)
      id = booking_or_id.is_a?(Integer) ? booking_or_id : booking_or_id.id
      sub_space_booking_edit_path(sub_space_booking_id: id)
    end

    def update_path(booking_or_id)
      id = booking_or_id.is_a?(Integer) ? booking_or_id : booking_or_id.id
      sub_space_booking_update_path(sub_space_booking_id: id)
    end

    it "renders the edit form for the owner of a PENDING booking" do
      log_in!(owner)
      booking = owned_booking
      get edit_path(booking)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Edit Booking")
      expect(response.body).to include("bookingEdit")
    end

    # owners are bounced from editing their own APPROVED bookings
    it "redirects owners away from editing their own APPROVED booking" do
      log_in!(owner)
      booking = owned_booking(status: @approved_status)
      get edit_path(booking)
      expect(response).to redirect_to(sub_space_booking_index_path)
      expect(flash[:alert])
        .to eq("You can't access this subspace booking.")
    end

    it "keeps a non-owner regular user out with the owner-or-admin alert" do
      log_in!(other)
      booking = owned_booking
      get edit_path(booking)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert])
        .to eq("You must be the owner of this booking or an admin to delete it.")
    end

    it "admins edit any booking (owner check passes for admins)" do
      admin = create(:user, :admin, booking_approval: true)
      log_in!(admin)
      booking = owned_booking
      get edit_path(booking)
      expect(response).to have_http_status(:ok)
    end

    it "answers a JSON update without leaving a notice for the next page" do
      log_in!(owner)
      booking = owned_booking
      patch update_path(booking), as: :json, params: {
        sub_space_booking: {
          start_time: "2027-03-03 12:00", end_time: "2027-03-03 13:00",
          name: "Moved", description: "D"
        }
      }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("status" => "ok")
      expect(booking.reload.name).to eq("Moved")

      get sub_space_booking_index_path
      expect(flash[:notice]).to be_nil
      expect(response.body).not_to include("Successfully updated booking")
    end

    it "non-owners can't reach update either" do
      log_in!(other)
      booking = owned_booking
      patch update_path(booking), params: {
        sub_space_booking: {
          start_time: "2027-03-03 12:00", end_time: "2027-03-03 13:00",
          name: "Hacked", description: "D"
        }
      }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert])
        .to eq("You must be the owner of this booking or an admin to delete it.")
      expect(booking.reload.name).not_to eq("Hacked")
    end

    it "moves a PENDING booking via PATCH + flash, storing the literal wall" do
      log_in!(owner)
      booking = owned_booking
      patch update_path(booking), params: {
        sub_space_booking: {
          start_time: "2027-03-03 12:00", end_time: "2027-03-03 13:00",
          name: "Moved", description: "D"
        }
      }
      expect(response).to redirect_to(
        sub_space_booking_index_path(anchor: "booking-calendar-tab", room: subspace.id)
      )
      expect(flash[:notice]).to eq("Successfully updated booking")
      expect(raw_utc_wall(booking.reload)).to eq("2027-03-03 17:00:00")
    end

    it "JSON PATCH update returns {status: ok}" do
      log_in!(owner)
      booking = owned_booking
      patch update_path(booking), as: :json, params: {
        sub_space_booking: {
          start_time: "2027-03-03 12:00", end_time: "2027-03-03 13:00",
          name: "Json", description: "D"
        }
      }
      expect(response.status).to eq(200)
      expect(response.parsed_body).to eq("status" => "ok")
      expect(booking.reload.name).to eq("Json")
      expect(booking.reload.booking_status.name)
        .to eq("Pending") # stays pending when updated
    end

    # the same bounce applies to PATCH update
    it "bounces an owner updating their own APPROVED booking with a permission alert" do
      log_in!(owner)
      booking = owned_booking(status: @approved_status)
      patch update_path(booking), params: {
        sub_space_booking: {
          start_time: "2027-03-03 12:00", end_time: "2027-03-03 13:00",
          name: "ApprovedEdit", description: "D"
        }
      }
      expect(response).to redirect_to(sub_space_booking_index_path(
        anchor: "booking-calendar-tab", room: subspace.id
      ))
      expect(flash[:alert])
        .to eq("You do not have permission to edit this booking")
      expect(booking.reload.name).not_to eq("ApprovedEdit")
    end

    it "invalid update re-renders the edit form HTML" do
      log_in!(owner)
      booking = owned_booking
      patch update_path(booking), params: {
        sub_space_booking: {
          start_time: "2027-03-03 12:00", end_time: "2027-03-03 10:00",
          name: "Bad", description: "D"
        }
      }
      expect(response.status).to eq(200)
      expect(response.body).to include("Edit Booking")
      # nothing got persisted; the wall is still the factory's literal 10:00
      expect(raw_utc_wall(booking.reload)).to eq("2027-03-03 10:00:00")
    end

    it "update accepts PATCH but 404s on PUT (route constraint)" do
      log_in!(owner)
      booking = owned_booking
      put update_path(booking), params: {
        sub_space_booking: { name: "Nope" }
      }
      expect(response.status).to eq(404)
      expect(booking.reload.name).not_to eq("Nope")
    end

    it "unknown booking id → ActiveRecord::RecordNotFound (404)" do
      log_in!(owner)
      get edit_path(99_999_999)
      expect(response.status).to eq(404)
      patch update_path(99_999_999),
            params: { sub_space_booking: { name: "x" } }
      expect(response.status).to eq(404)
    end
  end

  # ------------------------------------------------ approve / decline / publish

  describe "approve, decline, publish, bulk",
    mutant_expression: [
      "SubSpaceBookingController#approve",
      "SubSpaceBookingController#decline",
      "SubSpaceBookingController#publish",
      "SubSpaceBookingController#bulk_approve_decline",
    ] do
    let(:space) { create(:space) }
    let(:subspace) { create(:sub_space, space: space) }

    def booking_by(user, **attrs)
      set_booking_status!(
        create(:sub_space_booking,
               { sub_space: subspace, user: user,
                 start_time: DateTime.parse("2027-04-03 10:00"),
                 end_time: DateTime.parse("2027-04-03 11:00") }.merge(attrs)),
        @pending_status
      )
    end

    it "titles the pending series buttons in the page's language" do
      log_in!(create(:user, :admin, booking_approval: true))
      owner = create(:user, :regular_user, booking_approval: true)
      recurring = RecurringBooking.create!
      booking_by(owner, recurring_booking: recurring)
      booking_by(owner, recurring_booking: recurring,
                        start_time: DateTime.parse("2027-04-10 10:00"), end_time: DateTime.parse("2027-04-10 11:00"))

      titles = %w[en fr].map do |locale|
        get sub_space_booking_index_path(locale: locale)
        Capybara.string(response.body).all("#pendingBody .btn-group [title]", visible: :all).map { |b| b["title"] }
      end
      expect(titles).to eq([["Approve All", "Select Specific", "Reject All"],
                            ["Tout approuver", "Choisir les dates", "Tout refuser"]])
    end

    it "user gate on approve/decline" do
      log_in!(create(:user, :regular_user, booking_approval: true))
      booking = booking_by(create(:user, :regular_user, booking_approval: true))
      put sub_space_booking_approve_path(
        sub_space_booking_id: booking.id
      )
      expect(response).to redirect_to(root_path)
      expect(flash[:alert])
        .to eq("You don't have access to that page.")
      expect(status_name(booking)).to eq("Pending")
    end

    it "staff approve sets status + approved_by + approved_at" do
      staff = create(:user, :staff, booking_approval: true)
      log_in!(staff)
      booking = booking_by(create(:user, :regular_user, booking_approval: true))
      # freeze the clock AFTER login (the session expires 72h from sign-in, so
      # travelling to a distant fixed date would sign the staff user out)
      frozen_now = whole_second_now
      travel_to(frozen_now)

      put sub_space_booking_approve_path(
        sub_space_booking_id: booking.id
      )
      expect(response).to redirect_to(
        sub_space_booking_index_path(anchor: "booking-admin-tab")
      )
      expect(flash[:notice])
        .to eq("Booking for #{subspace.name} approved successfully.")
      expect(status_name(booking)).to eq("Approved")
      expect(booking.reload.approved_by_id).to eq(staff.id)
      expect(booking.approved_at).to eq(frozen_now)
    end

    it "approve unknown id → 404" do
      log_in!(create(:user, :admin, booking_approval: true))
      put sub_space_booking_approve_path(
        sub_space_booking_id: 99_999_999
      )
      expect(response.status).to eq(404)
    end

    it "decline flips the status" do
      staff = create(:user, :staff, booking_approval: true)
      log_in!(staff)
      booking = booking_by(create(:user, :regular_user, booking_approval: true))
      put sub_space_booking_decline_path(sub_space_booking_id: booking.id)
      expect(response).to redirect_to(
        sub_space_booking_index_path(anchor: "booking-admin-tab")
      )
      expect(flash[:notice])
        .to eq("Booking for #{subspace.name} declined successfully.")
      expect(status_name(booking)).to eq("Declined")
    end

    it "approve mails the owner once and not again when the booking was approved meanwhile" do
      staff = create(:user, :staff, booking_approval: true)
      log_in!(staff)
      booking = booking_by(create(:user, :regular_user, booking_approval: true))
      # another request approves the row after this one has loaded it
      allow(SubSpaceBooking).to receive(:find).and_wrap_original do |original, *args|
        loaded = original.call(*args)
        SubSpaceBooking.find_by(id: loaded.id).change_status!(@approved_status)
        loaded
      end

      perform_enqueued_jobs do
        put sub_space_booking_approve_path(sub_space_booking_id: booking.id)
      end

      expect(flash[:alert]).to eq("Booking for #{subspace.name} is no longer pending.")
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(booking.reload.approved_by_id).to be_nil
    end

    it "approve delivers the approved mail to the owner" do
      log_in!(create(:user, :staff, booking_approval: true))
      owner = create(:user, :regular_user, booking_approval: true)
      booking = booking_by(owner)
      perform_enqueued_jobs do
        put sub_space_booking_approve_path(sub_space_booking_id: booking.id)
      end
      expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[owner.email]])
    end

    it "the admin panel offers only the actions each booking can take" do
      log_in!(create(:user, :admin, booking_approval: true))
      owner = create(:user, :regular_user, booking_approval: true)
      approved = booking_by(owner, name: "ApprovedOne")
      approved.change_status!(@approved_status)
      declined = booking_by(owner, name: "DeclinedOne")
      declined.change_status!(@declined_status)

      get sub_space_booking_index_path
      page = Capybara.string(response.body)

      expect(page).not_to have_css("#approved-accordion form[action='#{sub_space_booking_decline_path(sub_space_booking_id: approved.id)}']", visible: :all)
      expect(page).not_to have_css("#declined-accordion form[action='#{sub_space_booking_approve_path(sub_space_booking_id: declined.id)}']", visible: :all)
      expect(page).to have_css("#approved-accordion", text: "ApprovedOne", visible: :all)
      expect(page).to have_css("#declined-accordion", text: "DeclinedOne", visible: :all)
    end

    it "the admin panel lists bookings that have no owner, such as imported calendar events" do
      log_in!(create(:user, :admin, booking_approval: true))
      owner = create(:user, :regular_user, booking_approval: true)
      booking_by(owner, name: "OwnedOne")
      past = { start_time: DateTime.parse("2020-04-03 10:00"), end_time: DateTime.parse("2020-04-03 11:00") }
      { "pending" => @pending_status, "approved" => @approved_status, "declined" => @declined_status }.each do |label, status|
        booking_by(nil, name: "Ownerless #{label}").change_status!(status)
        booking_by(nil, name: "Old ownerless #{label}", **past).change_status!(status)
      end

      get sub_space_booking_index_path
      expect(response).to have_http_status(:ok)
      page = Capybara.string(response.body)

      %w[pending approved declined].each do |label|
        expect(page).to have_css("tr", text: "Ownerless #{label}", visible: :all)
        expect(page).to have_css("tr", text: "Old ownerless #{label}", visible: :all)
      end
      expect(page.find("tr", text: "OwnedOne", visible: :all))
        .to have_link(owner.name, href: user_path(owner.username), visible: :all)
    end

    it "My Bookings shows each booking's own status" do
      owner = create(:user, :regular_user, booking_approval: true)
      log_in!(owner)
      booking_by(owner, name: "WaitingOne")
      booking_by(owner, name: "YesOne").change_status!(@approved_status)
      booking_by(owner, name: "NoOne").change_status!(@declined_status)

      get sub_space_booking_index_path
      page = Capybara.string(response.body)
      badge = ->(name) { page.find("tr", text: name, visible: :all).find(".badge.text-bg-warning, .badge.text-bg-success, .badge.text-bg-danger", visible: :all).text }

      expect([badge.call("WaitingOne"), badge.call("YesOne"), badge.call("NoOne")]).to eq(%w[Pending Approved Declined])
    end

    it "publish needs admin; admin toggles public/private" do
      log_in!(create(:user, :regular_user, booking_approval: true))
      booking = booking_by(create(:user, :regular_user, booking_approval: true),
                           public: false)
      put sub_space_booking_publish_path(sub_space_booking_id: booking.id)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      expect(booking.reload.public).to be(false)

      log_in!(create(:user, :admin, booking_approval: true))
      put sub_space_booking_publish_path(sub_space_booking_id: booking.id)
      expect(flash[:notice]).to eq("Booking made public successfully.")
      expect(booking.reload.public).to be(true)
      put sub_space_booking_publish_path(sub_space_booking_id: booking.id)
      expect(flash[:notice]).to eq("Booking made private successfully.")
      expect(booking.reload.public).to be(false)
    end

    it "stores the visibility asked for, so the same press twice keeps it" do
      admin = create(:user, :admin, booking_approval: true)
      log_in!(admin)
      booking = booking_by(create(:user, :regular_user, booking_approval: true), public: false)

      2.times { put sub_space_booking_publish_path(sub_space_booking_id: booking.id), params: { public: "true" } }
      expect(flash[:notice]).to eq("Booking made public successfully.")
      expect(booking.reload.public).to be(true)

      2.times { put sub_space_booking_publish_path(sub_space_booking_id: booking.id), params: { public: "false" } }
      expect(flash[:notice]).to eq("Booking made private successfully.")
      expect(booking.reload.public).to be(false)
    end

    it "sends the visibility the button names" do
      log_in!(create(:user, :admin, booking_approval: true))
      owner = create(:user, :regular_user, booking_approval: true)
      shown, hidden = [true, false].map do |public|
        set_booking_status!(booking_by(owner, public: public), @approved_status)
      end

      get sub_space_booking_index_path
      page = Nokogiri::HTML(response.body)
      sent = [shown, hidden].map do |booking|
        action = sub_space_booking_publish_path(sub_space_booking_id: booking.id)
        page.at_css("form[action='#{action}'] input[name='public']")&.[]("value")
      end

      expect(sent).to eq(%w[false true])
    end

    # bulk_approve_decline is staff/admin only (a regular
    # approved user is bounced; guest/staff paths: roles_request_spec).
    it "a regular signed-in user cannot bulk_approve_decline" do
      nobody = create(:user, :regular_user, booking_approval: true)
      log_in!(nobody)
      b1 = booking_by(create(:user, :regular_user, booking_approval: true))

      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: [b1.id], bulk_status: "approve" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      expect(status_name(b1)).to eq("Pending")
    end

    it "bulk_approve_decline edge flashes" do
      log_in!(create(:user, :staff))
      put bulk_approve_decline_sub_space_booking_index_path
      expect(flash[:alert]).to eq("No bookings selected.")

      b = booking_by(create(:user, :regular_user, booking_approval: true))
      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: [b.id], bulk_status: "wibble" }
      expect(flash[:alert]).to eq(I18n.t("errors.bookings.bulk_status_invalid"))
      expect(status_name(b)).to eq("Pending")
    end

    # Older code (an old container during a deploy, or after a rollback) writes only the status id.
    it "approve and bulk approve skip a booking whose status row says it is no longer pending" do
      log_in!(create(:user, :staff, booking_approval: true))
      b = booking_by(create(:user, :regular_user, booking_approval: true))
      b.update_columns(booking_status_id: @declined_status.id)

      perform_enqueued_jobs do
        put sub_space_booking_approve_path(sub_space_booking_id: b.id)
        put bulk_approve_decline_sub_space_booking_index_path,
            params: { sub_space_booking_ids: [b.id], bulk_status: "approve" }
      end

      expect(SubSpaceBooking.where(id: b.id).pick(:status, :booking_status_id)).to eq(["pending", @declined_status.id])
      expect(flash[:alert]).to be_present
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "bulk_approve_decline names the missing choice in French" do
      log_in!(create(:user, :staff))
      b = booking_by(create(:user, :regular_user, booking_approval: true))
      put bulk_approve_decline_sub_space_booking_index_path(locale: "fr"),
          params: { sub_space_booking_ids: [b.id], bulk_status: "wibble" }
      expect(flash[:alert]).to eq(I18n.t("errors.bookings.bulk_status_invalid", locale: :fr))
      expect(flash[:alert]).to include("Approuver")
    end
  end

  # ----------------------------------------------------------------- delete

  describe "delete + delete_remaining_recurring",
    mutant_expression: ["SubSpaceBookingController#delete", "SubSpaceBookingController#delete_remaining_recurring"] do
    let(:space) { create(:space) }
    let(:subspace) { create(:sub_space, space: space) }

    def booking_for(user, **attrs)
      set_booking_status!(
        create(:sub_space_booking, :with_old_status_row,
               **{ sub_space: subspace, user: user,
                   start_time: DateTime.parse("2027-04-03 10:00"),
                   end_time: DateTime.parse("2027-04-03 11:00") }.merge(attrs)),
        @approved_status
      )
    end

    it "owner delete works (status row unlinked first — architecture.md §5.3.1)" do
      owner = create(:user, :regular_user, booking_approval: true)
      log_in!(owner)
      booking = booking_for(owner)
      status_id = booking.sub_space_booking_status_id
      expect(status_id).to be_present

      delete sub_space_booking_delete_path(booking.id)
      expect(response).to redirect_to(
        sub_space_booking_index_path(anchor: "booking-tab")
      )
      expect(flash[:notice])
        .to(eq("Booking for #{subspace.name} deleted successfully."))
      expect(SubSpaceBooking.find_by(id: booking.id)).to be_nil
      expect(SubSpaceBookingStatus.find_by(id: status_id)).to be_nil
    end

    it "owner delete works for a booking with no old status row" do
      owner = create(:user, :regular_user, booking_approval: true)
      log_in!(owner)
      booking = create(:sub_space_booking, sub_space: subspace, user: owner,
                       start_time: DateTime.parse("2027-04-03 10:00"), end_time: DateTime.parse("2027-04-03 11:00"))
      expect(booking.sub_space_booking_status_id).to be_nil

      delete sub_space_booking_delete_path(booking.id)

      expect(SubSpaceBooking.find_by(id: booking.id)).to be_nil
    end

    it "non-owner hit gets the owner-or-admin alert and the row survives" do
      log_in!(create(:user, :regular_user, booking_approval: true))
      booking = booking_for(create(:user, :regular_user, booking_approval: true))
      delete sub_space_booking_delete_path(booking.id)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert])
        .to eq("You must be the owner of this booking or an admin to delete it.")
      expect(SubSpaceBooking.exists?(booking.id)).to be(true)
    end

    it "admins delete anyone's bookings" do
      log_in!(create(:user, :admin, booking_approval: true))
      booking = booking_for(create(:user, :regular_user, booking_approval: true))
      delete sub_space_booking_delete_path(booking.id)
      expect(flash[:notice])
        .to eq("Booking for #{subspace.name} deleted successfully.")
      expect(SubSpaceBooking.find_by(id: booking.id)).to be_nil
    end

    it "unknown id → 404 (raised by the before_action finder)" do
      log_in!(create(:user, :admin, booking_approval: true))
      delete sub_space_booking_delete_path(99_999_999)
      expect(response.status).to eq(404)
    end

    it "a delete from the booking page (JSON) answers 204 and leaves the notice for the reload" do
      owner = create(:user, :regular_user, booking_approval: true)
      log_in!(owner)
      booking = booking_for(owner)
      delete sub_space_booking_delete_path(booking.id), headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:no_content)
      expect(flash[:notice]).to eq("Booking for #{subspace.name} deleted successfully.")
      expect(SubSpaceBooking.find_by(id: booking.id)).to be_nil
    end

    it "a JSON delete of an unknown booking answers 404 with the error and a reference" do
      log_in!(create(:user, :admin, booking_approval: true))
      delete sub_space_booking_delete_path(99_999_999), headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body).to include("error" => I18n.t("errors.generic.not_found"),
                                              "reference" => response.request.request_id.first(8))
    end

    it "a JSON delete of the remaining occurrences answers 204" do
      owner = create(:user, :regular_user, booking_approval: true)
      log_in!(owner)
      recurring = RecurringBooking.create!
      booking = booking_for(owner, recurring_booking: recurring)
      delete delete_remaining_recurring_sub_space_booking_path(booking.id), headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:no_content)
      expect(SubSpaceBooking.exists?(booking.id)).to be(false)
    end

    it "delete_remaining_recurring clears from THIS booking onward" do
      owner = create(:user, :regular_user, booking_approval: true)
      log_in!(owner)
      recurring = RecurringBooking.create!
      b1 = booking_for(owner, recurring_booking: recurring)
      b2 = booking_for(owner, recurring_booking: recurring,
             start_time: DateTime.parse("2027-04-10 10:00"),
             end_time: DateTime.parse("2027-04-10 11:00"))
      delete delete_remaining_recurring_sub_space_booking_path(b1.id)
      expect(flash[:notice])
        .to eq("Remaining bookings for #{subspace.name} deleted successfully.")
      expect(SubSpaceBooking.where(id: [b1.id, b2.id])).to be_empty
    end

    describe "which occurrences go" do
      let(:owner) { create(:user, :regular_user, booking_approval: true) }
      let(:recurring) { RecurringBooking.create! }

      def occurrence(day, user: owner, series: recurring)
        booking_for(user, recurring_booking: series,
                          start_time: DateTime.parse("2027-04-#{day} 10:00"),
                          end_time: DateTime.parse("2027-04-#{day} 11:00"))
      end

      it "removes this occurrence and the later ones of the series, and keeps the earlier ones" do
        log_in!(owner)
        chosen = occurrence(10)
        later = occurrence(17)
        earlier = occurrence(3)
        status_ids = [chosen, later].map(&:sub_space_booking_status_id)
        expect(status_ids).to all(be_present)

        delete delete_remaining_recurring_sub_space_booking_path(chosen.id)

        expect(response).to redirect_to(sub_space_booking_index_path(anchor: "booking-tab"))
        expect(SubSpaceBooking.where(id: [chosen.id, later.id])).to be_empty
        expect(SubSpaceBookingStatus.where(id: status_ids)).to be_empty
        expect(SubSpaceBooking.where(id: earlier.id)).to exist
        expect(SubSpaceBookingStatus.where(sub_space_booking_id: earlier.id)).to exist
      end

      it "keeps the bookings of other series, other people and one-off bookings, whatever their date" do
        log_in!(owner)
        chosen = occurrence(10)
        other_series = occurrence(17, series: RecurringBooking.create!)
        other_person = occurrence(17, user: create(:user, :regular_user, booking_approval: true),
                                      series: RecurringBooking.create!)
        one_off = booking_for(owner, start_time: DateTime.parse("2027-04-24 10:00"),
                                     end_time: DateTime.parse("2027-04-24 11:00"))
        series_size = SubSpaceBooking.count

        delete delete_remaining_recurring_sub_space_booking_path(chosen.id)

        expect(SubSpaceBooking.count).to eq(series_size - 1)
        expect(SubSpaceBooking.where(id: [other_series.id, other_person.id, one_off.id]).count).to eq(3)
        expect(SubSpaceBooking.where(id: chosen.id)).to be_empty
      end

      it "lets an admin clear the rest of someone else's series and no more" do
        log_in!(create(:user, :admin, booking_approval: true))
        earlier = occurrence(3)
        chosen = occurrence(10)
        later = occurrence(17)

        delete delete_remaining_recurring_sub_space_booking_path(chosen.id)

        expect(flash[:notice]).to eq("Remaining bookings for #{subspace.name} deleted successfully.")
        expect(SubSpaceBooking.where(id: [chosen.id, later.id])).to be_empty
        expect(SubSpaceBooking.where(id: earlier.id)).to exist
      end

      it "removes nothing when the booking belongs to someone else" do
        log_in!(create(:user, :regular_user, booking_approval: true))
        chosen = occurrence(10)
        later = occurrence(17)

        delete delete_remaining_recurring_sub_space_booking_path(chosen.id)

        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("sub_space_booking.messages.not_authorized"))
        expect(SubSpaceBooking.where(id: [chosen.id, later.id]).count).to eq(2)
      end

      it "removes none of the occurrences when one of them cannot be removed" do
        log_in!(owner)
        chosen = occurrence(10)
        later = occurrence(17)
        removed = 0
        allow_any_instance_of(SubSpaceBooking).to receive(:destroy!).and_wrap_original do |original, *args|
          removed += 1
          raise ActiveRecord::RecordNotDestroyed if removed == 2

          original.call(*args)
        end

        delete delete_remaining_recurring_sub_space_booking_path(chosen.id)

        expect(response).to have_http_status(:internal_server_error)
        expect(SubSpaceBooking.where(id: [chosen.id, later.id]).count).to eq(2)
        expect(SubSpaceBookingStatus.where(sub_space_booking_id: [chosen.id, later.id]).count).to eq(2)
      end
    end

    it "non-recurring bookings hit the not-attached notice" do
      owner = create(:user, :regular_user, booking_approval: true)
      log_in!(owner)
      booking = booking_for(owner)
      delete delete_remaining_recurring_sub_space_booking_path(booking.id)
      expect(flash[:notice])
        .to eq("Booking is not attached to a recurring booking.")
      expect(SubSpaceBooking.exists?(booking.id)).to be(true)
    end
  end

  # ------------------------------------------------ users + get_sub_space_booking + access

  describe "users / get_sub_space_booking / access requests",
    mutant_expression: [
      "SubSpaceBookingController#users",
      "SubSpaceBookingController#get_sub_space_booking",
      "SubSpaceBookingController#request_access",
      "SubSpaceBookingController#approve_access",
      "SubSpaceBookingController#deny_access",
      "SubSpaceBookingController#bulk_approve_access",
    ] do
    let(:space) { create(:space) }

    it "users is refused to regular users" do
      log_in!(create(:user, :regular_user, booking_approval: true))
      get users_sub_space_booking_index_path, params: { query: "abc" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert])
        .to eq("You don't have access to that page.")
    end

    describe "users typeahead" do
      before do
        log_in!(create(:user, :staff, booking_approval: true))
        create(:user, :regular_user, name: "Alice Anderson", username: "aanderson")
        create(:user, :regular_user, name: "Bob Brown", username: "alicefan")
        create(:user, :regular_user, name: "Carol Clark", username: "cclark")
      end

      def lookup(query)
        get users_sub_space_booking_index_path, params: { query: query }
        expect(response).to have_http_status(:ok)
        response.parsed_body
      end

      it "returns only id and name of the users matching the query, ignoring case" do
        json = lookup("ALICE")
        expect(json.map(&:keys).uniq).to eq([%w[id name]])
        expect(json.pluck("name")).to eq(["Alice Anderson", "Bob Brown"])
      end

      it "returns an empty list for a blank or missing query" do
        expect(lookup("")).to eq([])
        get users_sub_space_booking_index_path
        expect(response.parsed_body).to eq([])
      end

      it "leaves out deleted users and caps the list" do
        create(:user, :regular_user, name: "Alice Gone", deleted: true)
        create_list(:user, 11, :regular_user, name: "Zed Match")
        json = lookup("alice")
        expect(json.pluck("name")).not_to include("Alice Gone")
        expect(lookup("zed match").size).to eq(10)
      end
    end

    it "get_sub_space_booking admins/staff only: 404 on unknown id" do
      log_in!(create(:user, :admin, booking_approval: true))
      get get_sub_space_booking_sub_space_booking_index_path, params: { id: 99_999_999 }
      expect(response.status).to eq(404)

      booking = set_booking_status!(
        create(:sub_space_booking, sub_space: create(:sub_space, space: space),
               user: create(:user, :regular_user, booking_approval: true)),
        @pending_status
      )
      get get_sub_space_booking_sub_space_booking_index_path,
          params: { id: booking.id }
      expect(response.status).to eq(200)
      expect(response.parsed_body).to include(
        "id" => booking.id,
        "name" => booking.name,
        "sub_space_id" => booking.sub_space_id
      )
    end

    it "request_access says why a request with an unknown identity was not submitted" do
      user = create(:user, :regular_user, booking_approval: false)
      log_in!(user)

      put request_access_sub_space_booking_index_path, params: { comments: "please", identity: "Nobody" }
      expect(flash[:alert]).to start_with(I18n.t("errors.bookings.access_request_failed"))
      expect(flash[:alert]).to include(UserBookingApproval.human_attribute_name(:identity))
      expect(UserBookingApproval.where(user: user)).to be_empty
    end

    it "request_access gates blank comments and duplicate requests" do
      user = create(:user, :regular_user, booking_approval: false)
      log_in!(user)

      put request_access_sub_space_booking_index_path
      expect(response).to have_http_status(:unprocessable_content)
      expect(Nokogiri::HTML(response.body).at_css("#comments_error:not([hidden])").text)
        .to eq("Please provide a reason for booking access.")

      put request_access_sub_space_booking_index_path,
          params: { comments: "please", identity: "Other" }
      expect(flash[:notice]).to eq("Access request submitted successfully.")
      uba = UserBookingApproval.find_by!(user: user)
      expect(uba.identity).to eq("Other")
      expect(uba.approved).to be(false)

      # duplicate attempt does not create a second row
      put request_access_sub_space_booking_index_path,
          params: { comments: "again", identity: "GNG" }
      expect(flash[:alert]).to eq("You have already requested access.")
      expect(UserBookingApproval.where(user: user).count).to eq(1)
    end

    it "request_access identity 'JMTS' without a JMTS Space is saved, mailed to the default address and reported", :perform_jobs do
      user = create(:user, :regular_user, booking_approval: false)
      log_in!(user)
      expect(Rails.error).to receive(:report).with(
        having_attributes(message: a_string_including('no space named "JMTS"')), anything
      )
      put request_access_sub_space_booking_index_path,
          params: { comments: "j", identity: "JMTS" }
      expect(flash[:notice]).to eq("Access request submitted successfully.")
      expect(UserBookingApproval.find_by(user: user).identity).to eq("JMTS")
      expect(ActionMailer::Base.deliveries.flat_map(&:to)).to eq(["mtc@uottawa.ca"])
    end

    it "request_access identity 'JMTS' with a JMTS Space that has no managers is mailed to the default address", :perform_jobs do
      create(:space, name: "JMTS")
      user = create(:user, :regular_user, booking_approval: false)
      log_in!(user)
      put request_access_sub_space_booking_index_path,
          params: { comments: "j", identity: "JMTS" }
      expect(flash[:notice]).to eq("Access request submitted successfully.")
      expect(ActionMailer::Base.deliveries.flat_map(&:to)).to eq(["mtc@uottawa.ca"])
    end

    it "request_access identity 'JMTS' with a JMTS Space submits fine" do
      create(:space, :with_space_managers, name: "JMTS")
      user = create(:user, :regular_user, booking_approval: false)
      log_in!(user)
      put request_access_sub_space_booking_index_path,
          params: { comments: "j", identity: "JMTS" }
      expect(flash[:notice]).to eq("Access request submitted successfully.")
      expect(UserBookingApproval.find_by(user: user).identity).to eq("JMTS")
    end

    it "request_access identity 'Staff' without a supervisor saves nothing and lets the user retry" do
      user = create(:user, :regular_user, booking_approval: false)
      log_in!(user)
      put request_access_sub_space_booking_index_path,
          params: { comments: "hey", identity: "Staff" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(Nokogiri::HTML(response.body).at_css("#supervisor_error").text)
        .to eq("Please choose a staff member as your supervisor.")
      expect(UserBookingApproval.find_by(user: user)).to be_nil
      expect(ActionMailer::Base.deliveries).to be_empty

      supervisor = create(:user, :admin)
      perform_enqueued_jobs do
        put request_access_sub_space_booking_index_path,
            params: { comments: "hey", identity: "Staff", supervisor: supervisor.id }
      end
      expect(flash[:notice]).to eq("Access request submitted successfully.")
      expect(ActionMailer::Base.deliveries.flat_map(&:to)).to include(supervisor.email)
    end

    it "request_access identity 'Staff' with a supervisor id submits" do
      user = create(:user, :regular_user, booking_approval: false)
      log_in!(user)
      supervisor = create(:user, :admin)
      put request_access_sub_space_booking_index_path,
          params: { comments: "hey", identity: "Staff",
                    supervisor: supervisor.id }
      expect(flash[:notice]).to eq("Access request submitted successfully.")
      expect(UserBookingApproval.where(user: user).count).to eq(1)
    end

    it "approve_access with user_id grants a fresh 'Other' UBA" do
      admin = create(:user, :admin, booking_approval: true)
      log_in!(admin)
      fresh = create(:user, :regular_user, booking_approval: false)

      put approve_access_sub_space_booking_index_path, params: { user_id: fresh.id }
      expect(response).to redirect_to(
        sub_space_booking_index_path(anchor: "booking-admin-tab")
      )
      expect(flash[:notice]).to eq("Access granted successfully.")
      uba = UserBookingApproval.find_by!(user: fresh)
      expect(uba.approved).to be(true)
      expect(uba.identity).to eq("Other")
      expect(uba.staff_id).to eq(admin.id)
      expect(fresh.reload.booking_approval).to be(true)
    end

    it "deny_access revokes user approval and keeps the request as revoked" do
      admin = create(:user, :admin, booking_approval: true)
      log_in!(admin)
      user1 = create(:user, :regular_user, booking_approval: true)
      uba = UserBookingApproval.create!(user: user1, identity: "JMTS",
                                        status: "approved", comments: "why",
                                        date: Date.today)

      put deny_access_sub_space_booking_index_path, params: { id: uba.id }
      expect(response).to redirect_to(
        sub_space_booking_index_path(anchor: "booking-admin-tab")
      )
      expect(flash[:notice]).to eq("Booking access revoked successfully.")
      expect(uba.reload.status).to eq("revoked")
      expect(user1.reload.booking_approval).to be(false)
    end

    it "bulk_approve_access grants many approvals" do
      admin = create(:user, :admin, booking_approval: true)
      log_in!(admin)
      ubas = 2.times.map do
        u = create(:user, :regular_user, booking_approval: false)
        UserBookingApproval.create!(user: u, identity: "GNG", approved: false,
                                    comments: "gng", date: Date.today)
      end
      put bulk_approve_access_sub_space_booking_index_path,
          params: { user_booking_approval_ids: ubas.map(&:id) }
      expect(flash[:notice])
        .to eq("All selected access requests approved successfully.")
      expect(ubas.map { |uba| uba.reload.approved }).to all(be(true))
      expect(ubas.map { |uba| uba.user.reload.booking_approval }).to all(be(true))
    end

    it "bulk_approve_access with nothing selected alerts" do
      log_in!(create(:user, :admin, booking_approval: true))
      put bulk_approve_access_sub_space_booking_index_path
      expect(flash[:alert]).to eq("No approvals selected.")
    end
  end
end
