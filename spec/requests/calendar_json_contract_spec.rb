# frozen_string_literal: true

require "rails_helper"

# FORENSIC contract spec for GET /sub_space_booking/bookings?room=<sub_space_id>
# (SubSpaceBookingController#bookings) — the JSON payload consumed by the
# FullCalendar feed on the booking page. This file pins the *literal wire
# format* so any refactor (or Rails upgrade) must keep the exact keys,
# formatting and ordering that the JS currently depends on.
#
# Wire contract pinned here:
#   - array of event objects, keys in construction order: id, title, start,
#     end, color, viewable (whether the viewer may open the booking's details:
#     true for staff and admins, false for everyone else)
#   - id: "booking_<booking.id>_<booking.sub_space_id>"
#   - start/end: the stored timestamp wall, evaluated as UTC on readback and
#     re-formatted in the app zone ("Eastern Time (US & Canada)") as
#     iso8601 with 3 millisecond digits: "YYYY-MM-DDTHH:MM:00.000-04:00"
#     (April → EDT -04:00). The value the user typed into the form is NOT
#     preserved through create → feed (controller create shifts it +4/+5).
#   - title: "#{name} - #{description}" for public/own/admin-visible events,
#     + " (Pending)" suffix for PENDING status,
#     + " - #{user.name}" suffix ONLY for admins viewing other users'
#     bookings, "Space Booked" for private other-user events, "Space Blocked"
#     for private blocking bookings shown to anyone but an admin
#   - color: one of the SubSpaceBooking::COLOR_LEGEND hexes
#   - only APPROVED + PENDING rows appear (DECLINED filtered out)

RSpec.describe "Bookings feed JSON contract",
  :booking_clock,
  type: :request,
  mutant_expression: "SubSpaceBookingController*" do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    @declined_status = create(:booking_status, :rejected)
  end

  let(:space) { create(:space) }
  let(:subspace) { create(:sub_space, space: space) }
  let(:viewer) { create(:user, :regular_user, booking_approval: true) }
  let(:admin) { create(:user, :admin, booking_approval: true) }
  let(:owner) { create(:user, :regular_user, booking_approval: true) }

  # Booking factory creates a Pending booking; give it the wanted status.
  def set_booking_status!(booking, status_row)
    booking.change_status!(status_row)
    booking
  end

  # Real login (sessions_controller#authenticate): null_store cache in the
  # test env means the login rate limit never trips in tests.
  def log_in!(user)
    post login_authentication_path,
         params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  def approved_booking(**attrs)
    set_booking_status!(
      create(:sub_space_booking, { sub_space: subspace, user: owner,
             start_time: DateTime.parse("2027-04-01 10:00"),
             end_time: DateTime.parse("2027-04-01 11:00") }.merge(attrs)),
      @approved_status
    )
  end

  def fetch(room: subspace.id, user: viewer, locale: nil)
    log_in!(user)
    get bookings_sub_space_booking_index_path, params: { room: room, locale: locale }.compact
    expect(response).to have_http_status(:ok)
    response.body
  end

  it "pins the literal body for a public confirmed booking (keys + order + 3ms EDT timestamps)" do
    approved_booking(name: "Kappa", description: "Session",
                     public: true,
                     start_time: DateTime.parse("2027-04-01 10:00"),
                     end_time: DateTime.parse("2027-04-01 11:00"))
    booking = SubSpaceBooking.find_by!(name: "Kappa")

    # offset-0 DateTime stores the literal wall (10:00/11:00); feed shows it
    # UTC-evaluated + reformatted in Eastern (-04:00 for April EDT).
    expect(fetch).to eq(
      [
        {
          id: "booking_#{booking.id}_#{subspace.id}",
          title: "Kappa - Session",
          start: "2027-04-01T06:00:00.000-04:00",
          end: "2027-04-01T07:00:00.000-04:00",
          color: "#497979",
          viewable: false
        }
      ].to_json
    )
  end

  it "appends (Pending), keeps milliseconds .000 and lists keys first" do
    booking = approved_booking(name: "P", description: "D", public: true)
    booking.change_status!(@pending_status)

    body = JSON.parse(fetch)
    expect(body.size).to eq(1)
    expect(body.first.keys).to eq(%w[id title start end color viewable])
    expect(body.first["title"]).to eq("P - D (Pending)")
    expect(body.first["start"]).to end_with(".000-04:00")
    expect(body.first["color"]).to eq("#FFA500")
  end

  it "tells staff and admins, but not regular users, that a booking can be opened" do
    approved_booking(name: "V", description: "D")
    staff = create(:user, :staff, booking_approval: true)

    expect(JSON.parse(fetch(user: viewer)).first["viewable"]).to be(false)
    expect(JSON.parse(fetch(user: owner)).first["viewable"]).to be(false)
    expect(JSON.parse(fetch(user: staff)).first["viewable"]).to be(true)
    expect(JSON.parse(fetch(user: admin)).first["viewable"]).to be(true)
  end

  it "hides other users' private bookings behind 'Space Booked'" do
    approved_booking(name: "S", description: "D", public: false)
    expect(JSON.parse(fetch).first["title"]).to eq("Space Booked")
  end

  it "shows 'Space Blocked' for blocking bookings to regular users and staff, and the details to admins" do
    approved_booking(name: "B", description: "D", public: false, blocking: true)
    staff = create(:user, :staff, booking_approval: true)
    expect(JSON.parse(fetch).first["title"]).to eq("Space Blocked")
    expect(JSON.parse(fetch(user: staff)).first)
      .to include("title" => "Space Blocked", "color" => "#ABABABFF")
    expect(JSON.parse(fetch(user: admin)).first)
      .to include("title" => "B - D - #{owner.name}", "color" => "#ABABABFF")
  end

  it "names blocked, hidden and pending entries in French for a French-speaking viewer" do
    approved_booking(name: "B", description: "D", public: false, blocking: true)
    approved_booking(name: "S", description: "D", public: false,
                     start_time: DateTime.parse("2027-04-01 12:00"), end_time: DateTime.parse("2027-04-01 13:00"))
    approved_booking(name: "P", description: "D", public: true,
                     start_time: DateTime.parse("2027-04-01 14:00"), end_time: DateTime.parse("2027-04-01 15:00"))
      .change_status!(@pending_status)

    titles = JSON.parse(fetch(locale: "fr")).pluck("title")
    expect(titles).to eq(["Espace bloqué", "Espace réservé", "P - D (en attente)"])
  end

  it "keeps the English titles for an English-speaking viewer" do
    approved_booking(name: "S", description: "D", public: false)
      .change_status!(@pending_status)
    expect(JSON.parse(fetch(locale: "en")).first["title"]).to eq("Space Booked (Pending)")
  end

  it "lists bookings by start time, then id, whatever order they were created in" do
    late = approved_booking(name: "Late", description: "Brief",
                            start_time: DateTime.parse("2027-04-02 10:00"),
                            end_time: DateTime.parse("2027-04-02 11:00"))
    early = approved_booking(name: "Early", description: "Brief",
                             start_time: DateTime.parse("2027-04-01 09:00"),
                             end_time: DateTime.parse("2027-04-01 10:00"))
    tie = approved_booking(name: "Tie", description: "Brief",
                           start_time: DateTime.parse("2027-04-02 10:00"),
                           end_time: DateTime.parse("2027-04-02 12:00"))
    body = JSON.parse(fetch)
    expect(body.map { |e| e["id"] })
      .to eq([early, late, tie].map { |b| "booking_#{b.id}_#{subspace.id}" })
  end

  it "includes the admin name suffix for admin pending views" do
    booking = approved_booking(name: "O2", description: "D", public: false)
    booking.change_status!(@pending_status)
    expect(JSON.parse(fetch(user: admin)).first["title"])
      .to eq("O2 - D (Pending) - #{owner.name}")
  end

  it "excludes declined bookings" do
    booking = approved_booking(name: "Gone", description: "D", public: true)
    booking.change_status!(@declined_status)
    expect(fetch).to eq("[]")
  end

  it "returns an empty array without a room/without bookings" do
    expect(fetch(room: nil)).to eq("[]")
  end
end
