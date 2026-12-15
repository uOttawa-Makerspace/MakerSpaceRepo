# frozen_string_literal: true

require "rails_helper"

# The MakerRoom pages and their header read their wording from the locale files: each page keeps its English
# wording, and under ?locale=fr none of that English is left. What is checked is what a reader meets: the
# page's text (whitespace collapsed, as a browser shows it), the placeholders, button values, titles and labels,
# the dates the recurring-approval modal lists, and the booking modal's titles.
RSpec.describe "MakerRoom pages by language",
  :booking_clock,
  type: :request,
  mutant_expression: "SubSpaceBookingController*" do
  before do
    @pending = create(:booking_status, :pending)
    @approved = create(:booking_status, :approved)
    @declined = create(:booking_status, :rejected)
  end

  let(:space) { create(:space, name: "Maker Hall") }
  let(:room) { create(:sub_space, space: space, name: "Salle A") }
  let(:admin) { create(:user, :admin, name: "Ada Admin", booking_approval: true) }
  let(:member) { create(:user, :regular_user, name: "Max Membre", booking_approval: true) }

  def log_in!(account)
    post login_authentication_path, params: { username_email: account.username, password: "asa32A353#" }
    follow_redirect!
  end

  def booking(status, day, user: admin, **attrs)
    create(:sub_space_booking, { sub_space: room, user: user, name: "Réunion", description: "Équipe robotique",
                                 start_time: Time.zone.parse("#{day} 10:00"),
                                 end_time: Time.zone.parse("#{day} 11:00") }.merge(attrs))
      .tap { |row| row.change_status!(status) }
  end

  # One booking of every kind the admin page lists, and one access request of each kind.
  def fill_admin_queues
    create(:sub_space, space: space, name: "Salle B")
    { "2027-03-16" => @pending, "2027-03-17" => @approved, "2027-03-18" => @declined, "2026-06-01" => @pending,
      "2026-06-02" => @approved, "2026-06-03" => @declined }.each { |day, status| booking(status, day) }
    booking(@approved, "2027-03-19", public: true)
    series = RecurringBooking.create!
    %w[2027-03-22 2027-03-29].each { |day| booking(@pending, day, user: member, recurring_booking: series) }
    request_access(create(:user, :regular_user, name: "Rita Demande", booking_approval: false))
    request_access(member, status: "approved", staff: admin)
  end

  def request_access(user, **attrs)
    UserBookingApproval.create!(user: user, identity: "Other", comments: "Projet", date: Date.new(2026, 11, 20),
                                **attrs)
  end

  def shown_attributes
    %w[placeholder title aria-label data-dates data-booking-modal-new-title-value data-booking-modal-update-title-value]
  end

  def attribute_texts(html)
    html.css(shown_attributes.map { |name| "[#{name}]" }.join(","))
        .flat_map { |node| shown_attributes.filter_map { |name| node[name] } }
  end

  # What the page shows a reader, as one string: its text, the attributes above and the values of its buttons.
  def shown
    html = Nokogiri::HTML(response.body)
    buttons = html.css("input[type=submit]").map { |node| node["value"] }
    [html.at_css("body").text, *attribute_texts(html), *buttons].join(" | ").gsub(/[[:space:]]+/, " ")
  end

  def headers(selector)
    Nokogiri::HTML(response.body).css("#{selector} th").map { |cell| cell.text.squish }
  end

  def visit(path, locale)
    get path, params: { locale: locale }
    expect(response).to have_http_status(:ok)
    shown
  end

  def calendar_page = sub_space_booking_index_path(room: room.id)

  def calendar_en = [
    "MakerRoom", "Book Room", "My Bookings", "Admin Panel", "Salle A Calendar", "Event Legend",
    "Your Pending Bookings", "Your Confirmed Bookings", "Other Pending Bookings", "Other Confirmed Bookings",
    "Blocking Bookings", "Error",
    "New Booking", "Name or Organization", "e.g., John Doe, uoRover", "Description of Event / Meeting",
    "e.g., Client Meeting 1, Electrical Team Meeting", "Start Date", "End Date",
    "The End Date needs to be greater than the Start Date.", "Subspace", "Is this a recurring booking?",
    "Recurring End Date", "Recurring Frequency", "Weekly", "Monthly", "Block from booking in this timeframe?",
    "Delete...", "This only", "This and rest", "Close", "Book", "Update",
    "Approved", "Declined", "Pending", "Mar 17, 2027 10:00 AM", "Mar 17, 2027 11:00 AM"
  ]

  def admin_en = [
    "Booking Admin Panel", "Pending Bookings", "Displaying 1 - 3 of 3 bookings", "Displaying 1 - 2 of 2 bookings",
    "Displaying 1 - 1 of 1 bookings", "Recurring (2)", "From: Mar 22, 2027", "Approve", "Reject",
    "Bulk Approve Selected", "Bulk Reject Selected", "Accepted Bookings", "Make Private", "Make Public", "Private",
    "Declined Bookings", "Manage User Permissions", "Permit Access", "Pending Requests", "Approved Users", "Revoke",
    "Expired Pending Bookings", "Expired Accepted Bookings", "Expired Declined Bookings", "Mar 16, 2027",
    "10:00 AM - 11:00 AM", "Jun 1, 2026", "Dec 1, 2026", "Approve All", "Select Specific", "Reject All",
    "Select Recurring Dates to Approve", "Select all", "Select none", "Cancel", "Approve Selected",
    "Mar 22 (10:00am-11:00am)"
  ]

  def my_bookings_en = ["Space", "Name", "Description", "Start Time", "End Time", "Status", "Actions"]

  def admin_headers_en = [
    "", "Room", "Event Details", "User", "Schedule", "Actions",
    "Room", "Event Details", "User", "Schedule", "Status", "Actions",
    "Room", "Event Details", "User", "Schedule",
    "", "Name", "Reason", "Date", "Actions",
    "Name", "Reason", "Approved By", "Actions",
    "Room", "Event Details", "User", "Schedule",
    "Room", "Event Details", "User", "Schedule",
    "Room", "Event Details", "User", "Schedule"
  ]

  def request_en = [
    "Request Booking Access", "You do not have permission to book rooms yet. Please request access below.",
    "Please select which best describes you:", "JMTS team member", "Staff member", "Student involved with GNG courses",
    "Supervisor", "Reason for Booking Access *", "Please explain why you need access to book rooms", "Submit Request"
  ]

  def edit_en = [
    "Edit Booking", "Event Name", "Task Description", "Time Slot", "Start Time", "End Time", "Update Booking",
    "Delete Booking Permanently"
  ]

  describe "the room calendar and the admin panel" do
    before do
      fill_admin_queues
      log_in!(admin)
    end

    it "keeps their English wording" do
      text = visit(calendar_page, "en")

      expect(text).to include(*calendar_en, *admin_en)
      expect(headers("#my-booking-table")).to eq(my_bookings_en)
      expect(headers("#booking-admin-tab")).to eq(admin_headers_en)
    end

    it "is in French" do
      text = visit(calendar_page, "fr")

      expect(text).to include(
        "MakerRoom", "Réserver une salle", "Mes réservations", "Calendrier de Salle A", "Vos réservations en attente",
        "Nouvelle réservation", "Nom ou organisation", "Administration des réservations",
        "Affichage de 1 à 3 sur 3 réservations", "Récurrente (2)", "À partir du 22 mars 2027", "Rendre publique",
        "17 mars 2027 10:00", "22 mars (10:00-11:00)", "1 juin 2026"
      )
      # "Description", "Date", "Actions" and "Public" read the same, or nearly, in French.
      english = calendar_en + admin_en + ["Update Booking"] - %w[MakerRoom]
      expect(english).to all(satisfy { |phrase| !text.include?(phrase) })
      expect(headers("#my-booking-table"))
        .to eq(["Espace", "Nom", "Description", "Heure de début", "Heure de fin", "Statut", "Actions"])
      expect(headers("#booking-admin-tab") & (admin_headers_en - ["", "Date", "Actions"])).to eq([])
    end
  end

  describe "a room not chosen yet and no bookings" do
    before { log_in!(member) }

    it "keeps its English wording" do
      expect(visit(sub_space_booking_index_path, "en")).to include(
        "Please select a room to view the availability calendar.", "No bookings found."
      )
    end

    it "is in French" do
      text = visit(sub_space_booking_index_path, "fr")

      expect(text).to include("Veuillez choisir une salle pour voir le calendrier des disponibilités.",
                              "Aucune réservation trouvée.")
      expect(text).not_to include("Please select a room", "No bookings found.")
    end
  end

  describe "the access request form" do
    before { log_in!(create(:user, :regular_user, booking_approval: false)) }

    it "keeps its English wording" do
      expect(visit(sub_space_booking_index_path, "en")).to include(*request_en)
    end

    it "is in French" do
      text = visit(sub_space_booking_index_path, "fr")

      expect(text).to include("Demander l'accès aux réservations", "Envoyer la demande", "Superviseur")
      expect(request_en).to all(satisfy { |english| !text.include?(english) })
    end
  end

  describe "a pending access request" do
    before do
      user = create(:user, :regular_user, booking_approval: false)
      UserBookingApproval.create!(user: user, identity: "Other", comments: "Projet", date: Date.new(2026, 11, 20))
      log_in!(user)
    end

    it "keeps its English wording" do
      expect(visit(sub_space_booking_index_path, "en")).to include(
        "Access Pending", "Your request to access MakerRoom is currently pending approval."
      )
    end

    it "is in French" do
      text = visit(sub_space_booking_index_path, "fr")

      expect(text).to include("Accès en attente", "Votre demande d'accès à MakerRoom est en attente d'approbation.")
      expect(text).not_to include("Access Pending", "currently pending approval")
    end
  end

  describe "the booking edit page" do
    let(:edited) { booking(@pending, "2027-03-16") }

    before { log_in!(admin) }

    it "keeps its English wording" do
      expect(visit(sub_space_booking_edit_path(sub_space_booking_id: edited.id), "en")).to include(*edit_en)
    end

    it "is in French" do
      text = visit(sub_space_booking_edit_path(sub_space_booking_id: edited.id), "fr")

      expect(text).to include("Modifier la réservation", "Plage horaire", "Supprimer définitivement la réservation")
      expect(edit_en).to all(satisfy { |english| !text.include?(english) })
    end
  end
end
