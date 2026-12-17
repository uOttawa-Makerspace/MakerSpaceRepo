# frozen_string_literal: true

require "rails_helper"

# Booking a recurring series (SubSpaceBookingController#create): every occurrence is booked, or none is. The mail
# goes out once the series is saved, for its first occurrence.
RSpec.describe "Sub space booking series",
  :booking_clock,
  type: :request,
  mutant_expression: "SubSpaceBookingController#create" do
  before do
    create(:booking_status, :pending)
    create(:booking_status, :approved)
    ActionMailer::Base.deliveries.clear
  end

  let(:manager) { create(:user, :admin, email: "room.manager@example.com") }
  let(:space) { create(:space).tap { |s| s.space_managers << manager } }
  let(:approval_room) do
    create(:sub_space, space: space, name: "Laser Room", approval_required: true, max_automatic_approval_hour: nil)
  end
  let(:open_room) { create(:sub_space, space: space, name: "Open Room", approval_required: false) }
  let(:user) { create(:user, :regular_user, booking_approval: true, email: "booker@example.com") }
  let(:admin) { create(:user, :admin, booking_approval: true, email: "booking.admin@example.com") }

  def log_in!(person)
    post login_authentication_path, params: { username_email: person.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  def post_booking(room, name: "Weekly", start_on: "2027-04-03", end_on: nil, **extra)
    recurring = end_on ? { recurring: true, recurring_frequency: "weekly", recurring_end: end_on } : {}
    post sub_space_booking_index_path, as: :json,
                                       params: { sub_space_booking: {
                                         sub_space_id: room.id, start_time: "#{start_on} 10:00",
                                         end_time: "#{start_on} 11:00", name: name, description: "D"
                                       }.merge(recurring).merge(extra) }
  end

  def block!(room, day, name: "Block")
    create(:sub_space_booking, sub_space: room, user: admin, name: name, blocking: true,
                               start_time: Time.zone.parse("#{day} 10:30"), end_time: Time.zone.parse("#{day} 11:30"))
  end

  def days_of(name)
    SubSpaceBooking.where(name: name).order(:start_time).map { |b| b.start_time.in_time_zone.strftime("%Y-%m-%d") }
  end

  describe "when every occurrence can be booked" do
    it "books a full weekly series in one group and mails once", :perform_jobs do
      log_in!(user)
      post_booking(approval_room, end_on: "2027-04-24")

      expect(response).to have_http_status(:no_content)
      rows = SubSpaceBooking.where(name: "Weekly").order(:start_time)
      expect(days_of("Weekly")).to eq(%w[2027-04-03 2027-04-10 2027-04-17 2027-04-24])
      expect(rows.map(&:recurring_booking_id).uniq.size).to eq(1)
      expect(rows.map(&:recurring_booking_id)).to all(be_present)
      expect(RecurringBooking.count).to eq(1)
      expect(ActionMailer::Base.deliveries.map { |m| [m.to, m.subject] })
        .to eq([[["room.manager@example.com"], "Booking needs approval"]])
    end

    it "books one booking without a series group" do
      log_in!(user)
      post_booking(approval_room)

      expect(response).to have_http_status(:no_content)
      expect(SubSpaceBooking.where(name: "Weekly").sole.recurring_booking_id).to be_nil
      expect(RecurringBooking.count).to eq(0)
    end

    it "saves every occurrence of a room that needs approval as pending" do
      log_in!(user)
      post_booking(approval_room, end_on: "2027-04-17")

      expect(SubSpaceBooking.where(name: "Weekly").map { |b| [b.status, b.booking_status.status] }.uniq)
        .to eq([%w[pending pending]])
    end

    it "approves every occurrence of a room that needs no approval and mails the booker and managers", :perform_jobs do
      log_in!(user)
      post_booking(open_room, end_on: "2027-04-17")

      expect(SubSpaceBooking.where(name: "Weekly").map { |b| [b.status, b.booking_status.status] }.uniq)
        .to eq([%w[approved approved]])
      expect(ActionMailer::Base.deliveries.map { |m| [m.to, m.subject] }).to contain_exactly(
        [["booker@example.com"], "Booking approved"], [["room.manager@example.com"], "Booking automatically approved."]
      )
    end

    it "approves every occurrence an admin books and mails the admin once", :perform_jobs do
      log_in!(admin)
      post_booking(approval_room, end_on: "2027-04-17")

      expect(SubSpaceBooking.where(name: "Weekly").map(&:status).uniq).to eq(["approved"])
      expect(ActionMailer::Base.deliveries.map { |m| [m.to, m.subject] })
        .to eq([[["booking.admin@example.com"], "Booking approved"]])
    end
  end

  describe "when an occurrence is refused" do
    it "saves none of the series, mails nobody and names the refused date and why", :perform_jobs do
      block!(approval_room, "2027-04-24")
      log_in!(user)
      post_booking(approval_room, end_on: "2027-04-24")

      expect(response).to have_http_status(:unprocessable_content)
      expect(SubSpaceBooking.where(name: "Weekly")).to be_empty
      expect(RecurringBooking.count).to eq(0)
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(response.parsed_body).to include(
        "errors" => ["TimeSlot This time slot is already booked."], "failed" => ["2027-04-24"],
        "summary" => "The series was not created, so nothing was booked. " \
                     "Not booked: 2027-04-24 (This time slot is already booked.)."
      )
    end

    it "saves none of ten weekly occurrences when seven of them are refused" do
      %w[2027-04-24 2027-05-01 2027-05-08 2027-05-15 2027-05-22 2027-05-29 2027-06-05].each_with_index do |day, i|
        block!(approval_room, day, name: "Block#{i}")
      end
      log_in!(user)
      post_booking(approval_room, end_on: "2027-06-05")

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["failed"].size).to eq(7)
      expect(SubSpaceBooking.where(name: "Weekly")).to be_empty
      expect(RecurringBooking.count).to eq(0)
    end

    it "does not book the free occurrences when the same series is sent again" do
      block!(approval_room, "2027-04-17")
      log_in!(user)
      2.times { post_booking(approval_room, end_on: "2027-04-24") }

      expect(response).to have_http_status(:unprocessable_content)
      expect(SubSpaceBooking.where(name: "Weekly")).to be_empty
    end

    it "lists every refused date with its reason" do
      block!(approval_room, "2027-04-10", name: "Block1")
      block!(approval_room, "2027-04-24", name: "Block2")
      log_in!(user)
      post_booking(approval_room, end_on: "2027-04-24")

      expect(response.parsed_body["failed"]).to eq(%w[2027-04-10 2027-04-24])
      expect(response.parsed_body["summary"]).to eq(
        "The series was not created, so nothing was booked. Not booked: " \
        "2027-04-10 (This time slot is already booked.), 2027-04-24 (This time slot is already booked.)."
      )
      expect(SubSpaceBooking.where(name: "Weekly")).to be_empty
    end

    it "refuses the whole series when an occurrence breaks the room's weekly hours" do
      approval_room.update!(maximum_booking_hours_per_week: 1.5)
      create(:sub_space_booking, sub_space: approval_room, user: user, name: "Earlier",
                                 start_time: Time.zone.parse("2027-04-10 14:00"),
                                 end_time: Time.zone.parse("2027-04-10 15:00"))
      log_in!(user)
      post_booking(approval_room, end_on: "2027-04-17")

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["failed"]).to eq(["2027-04-10"])
      expect(SubSpaceBooking.where(name: "Weekly")).to be_empty
    end

    it "tells an HTML request with the summary and saves nothing" do
      block!(approval_room, "2027-04-24")
      log_in!(user)
      post sub_space_booking_index_path,
           params: { sub_space_booking: {
             sub_space_id: approval_room.id, start_time: "2027-04-03 10:00", end_time: "2027-04-03 11:00",
             name: "Weekly", description: "D", recurring: true,
             recurring_frequency: "weekly", recurring_end: "2027-04-24"
           } }.to_json,
           headers: { "CONTENT_TYPE" => "application/json", "ACCEPT" => "text/html" }

      expect(response).to redirect_to(
        sub_space_booking_index_path(anchor: "booking-calendar-tab", room: approval_room.id)
      )
      expect(flash[:alert]).to eq("The series was not created, so nothing was booked. " \
                                  "Not booked: 2027-04-24 (This time slot is already booked.).")
      expect(SubSpaceBooking.where(name: "Weekly")).to be_empty
    end

    it "keeps an admin's room block series whole when it overlaps nothing" do
      log_in!(admin)
      post_booking(approval_room, name: "Closed", end_on: "2027-04-17", blocking: true)

      expect(response).to have_http_status(:no_content)
      expect(days_of("Closed")).to eq(%w[2027-04-03 2027-04-10 2027-04-17])
    end
  end
end
