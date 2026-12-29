# frozen_string_literal: true

require "rails_helper"

# The booking page outside the calendar (its Stimulus controllers):
# the access-request form, the tabs, the admin panel's selection boxes, the
# recurring-approval modal and the user search.

RSpec.describe "Sub-space booking: access and admin panel", :booking_clock, type: :system do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    @declined_status = create(:booking_status, :rejected)
  end

  let(:space) { create(:space, name: "Maker Hall") }
  let(:subspace) { create(:sub_space, space: space, name: "Laser Room") }
  let(:admin) { create(:user, :admin, name: "Ada Admin", booking_approval: true) }
  let(:eastern) { ActiveSupport::TimeZone["Eastern Time (US & Canada)"] }

  def open_admin_panel(path = sub_space_booking_index_path(room: subspace.id, anchor: "booking-admin-tab"))
    log_in_as(admin, to: path)
    expect(page).to have_css("#booking-admin-tab.active.show", visible: :all)
  end

  def pending_booking(name, start: eastern.local(2027, 3, 16, 10), **attrs)
    create(:sub_space_booking, sub_space: subspace, name: name, start_time: start, end_time: start + 1.hour, **attrs)
  end

  describe "the access request form" do
    let(:newcomer) { create(:user, :regular_user, name: "Nina Newcomer", booking_approval: false) }

    it "shows the supervisor list only for the Staff identity", js: true, skip_bullet: true do
      log_in_as(newcomer, to: sub_space_booking_index_path(room: subspace.id))

      expect(page).to have_css("#supervisor-select", visible: :hidden)
      choose "identity_staff"
      expect(page).to have_css("#supervisor-select", visible: :visible)
      choose "identity_gng"
      expect(page).to have_css("#supervisor-select", visible: :hidden)
      choose "identity_staff"
      choose "identity_other"
      expect(page).to have_css("#supervisor-select", visible: :hidden)
    end

    it "records a request with the identity and reason given", js: true, skip_bullet: true do
      log_in_as(newcomer, to: sub_space_booking_index_path(room: subspace.id))
      choose "identity_other"
      fill_in "comments", with: "Capstone laser cutting"
      click_button "Submit Request"

      expect_flash("Access request submitted successfully.")
      request = UserBookingApproval.find_by!(user: newcomer)
      expect(request.identity).to eq("Other")
      expect(request.comments).to eq("Capstone laser cutting")
      expect(request.approved).to be(false)
    end
  end

  describe "the tabs" do
    it "switches between Book Room, My Bookings and Admin Panel without leaving the page", js: true, skip_bullet: true do
      log_in_as(admin, to: sub_space_booking_index_path(room: subspace.id))

      expect(page).to have_css("#booking-calendar-tab.active.show", visible: :all)
      find("#booking-tab-btn").click
      expect(page).to have_css("#booking-tab.active.show", visible: :all)
      expect(page).to have_css("#booking-calendar-tab:not(.active)", visible: :all)
      expect(page).to have_css("#booking-tab-btn.active")
      expect(page).to have_css("#booking-calendar-tab-btn:not(.active)")
      find("#booking-admin-tab-btn").click
      expect(page).to have_css("#booking-admin-tab.active.show", visible: :all)
      expect(page).to have_current_path(/room=#{subspace.id}/)
    end

    it "opens the tab named by the address anchor", js: true, skip_bullet: true do
      log_in_as(admin, to: "#{sub_space_booking_index_path(room: subspace.id)}#booking-tab")

      expect(page).to have_css("#booking-tab.active.show", visible: :all)
    end

    it "opens the admin tab when a page parameter of one of its tables is given", js: true, skip_bullet: true do
      log_in_as(admin, to: "#{sub_space_booking_index_path(room: subspace.id)}&approved_page=1")

      expect(page).to have_css("#booking-admin-tab.active.show", visible: :all)
    end
  end

  describe "the edit page" do
    let!(:booking) { pending_booking("Soldering club", user: admin) }

    def expect_date_time_pickers
      %w[start_time end_time].each do |field|
        expect(page).to have_css("#sub_space_booking_#{field}.flatpickr-input[type=hidden]", visible: :hidden)
        expect(page).to have_css("#sub_space_booking_#{field} + input[type=text]", visible: :visible)
        expect(page).to have_css("#sub_space_booking_#{field} ~ input", count: 1, visible: :all)
      end
    end

    it "gives the start and end fields date and time pickers on a full load", js: true, skip_bullet: true do
      log_in_as(admin, to: sub_space_booking_edit_path(sub_space_booking_id: booking.id))
      expect_date_time_pickers
    end

    it "gives the start and end fields date and time pickers when reached from My Bookings", js: true, skip_bullet: true do
      log_in_as(admin, to: "#{sub_space_booking_index_path(room: subspace.id)}#booking-tab")
      find("#booking-tab form[action='#{sub_space_booking_edit_path(sub_space_booking_id: booking.id)}'] button").click
      expect(page).to have_css("#bookingEdit")
      expect_date_time_pickers
    end

    it "keeps one picker per field on the edit page restored from the Turbo cache", js: true, skip_bullet: true do
      log_in_as(admin, to: sub_space_booking_edit_path(sub_space_booking_id: booking.id))
      expect_date_time_pickers
      page.execute_script("Turbo.visit(arguments[0])", sub_space_booking_index_path(room: subspace.id))
      expect(page).to have_css("#booking-tab-list")
      page.go_back
      expect(page).to have_css("#bookingEdit")
      expect_date_time_pickers
    end
  end

  describe "pending bookings" do
    let!(:first) { pending_booking("Soldering club") }
    let!(:second) { pending_booking("Robotics", start: eastern.local(2027, 3, 17, 10)) }

    it "ticks and clears every pending booking with the header box", js: true, skip_bullet: true do
      open_admin_panel
      find("#pending_bookings_select_all").check
      expect(page).to have_checked_field("booking_#{first.id}")
      expect(page).to have_checked_field("booking_#{second.id}")

      find("#pending_bookings_select_all").uncheck
      expect(page).to have_unchecked_field("booking_#{first.id}")
      expect(page).to have_unchecked_field("booking_#{second.id}")
    end

    it "approves the ticked bookings together", js: true, skip_bullet: true do
      open_admin_panel
      check "booking_#{first.id}"
      find("button[form=bulkApproveDeclineForm][value=approve]").click

      expect_flash("Bookings approved successfully.")
      expect(first.reload.booking_status).to eq(@approved_status)
      expect(second.reload.booking_status).to eq(@pending_status)
    end

    it "declines every booking when all are ticked and Bulk Reject is pressed", js: true, skip_bullet: true do
      open_admin_panel
      find("#pending_bookings_select_all").check
      click_button "Bulk Reject Selected"

      expect_flash("Bookings declined successfully.")
      expect([first, second].map { |b| b.reload.booking_status }).to all(eq(@declined_status))
    end

    it "approves a single booking with its own button", js: true, skip_bullet: true do
      open_admin_panel
      within(find("tr", text: "Soldering club")) { click_button "Approve" }

      expect_flash("approved successfully")
      expect(first.reload.booking_status).to eq(@approved_status)
    end
  end

  describe "a recurring request" do
    let!(:recurring) { RecurringBooking.create! }

    before do
      [eastern.local(2027, 3, 16, 10), eastern.local(2027, 3, 23, 10)].each do |start|
        pending_booking("Club night", start: start, recurring_booking_id: recurring.id)
      end
    end

    it "lists the series once, with the number of dates", js: true, skip_bullet: true do
      open_admin_panel

      expect(page).to have_css("table.table-sub-space-booking-pending tbody tr", count: 1)
      expect(page).to have_text("Recurring (2)")
    end

    it "approves every date with the double-check button", js: true, skip_bullet: true do
      open_admin_panel
      find("button[title='Approve All']").click

      expect_flash("Bookings approved successfully.")
      expect(SubSpaceBooking.where(name: "Club night").map { |b| b.booking_status }).to all(eq(@approved_status))
    end

    it "lists each date of the series in the select-dates dialog, all ticked, with select all and none", js: true, skip_bullet: true do
      open_admin_panel
      find("button[title='Select Specific']").click

      expect(page).to have_css("#approveRecurringModal.show", visible: :all)
      boxes = "#approveRecurringModal #recurring-checkboxes input[name='sub_space_booking_ids[]']"
      expect(page).to have_css(boxes, count: 2, visible: :all)
      expect(all(boxes, visible: :all).map(&:checked?)).to all(be(true))

      click_button "Select none"
      expect(all(boxes, visible: :all).map(&:checked?)).to all(be(false))
      click_button "Select all"
      expect(all(boxes, visible: :all).map(&:checked?)).to all(be(true))
    end

    it "approves only the dates left ticked in the dialog", js: true, skip_bullet: true do
      open_admin_panel
      find("button[title='Select Specific']").click
      wait_for_modal_ready("#approveRecurringModal")
      boxes = "#approveRecurringModal #recurring-checkboxes input[name='sub_space_booking_ids[]']"
      expect(page).to have_css(boxes, count: 2, visible: :all)
      last_date = SubSpaceBooking.where(name: "Club night").order(:start_time).last
      uncheck "rc_#{last_date.id}"
      expect(page).to have_unchecked_field("rc_#{last_date.id}")
      click_button "Approve Selected"

      expect_flash("Bookings approved successfully.")
      statuses = SubSpaceBooking.where(name: "Club night").order(:start_time).map(&:booking_status)
      expect(statuses.first).to eq(@approved_status)
      expect(statuses.last).not_to eq(@approved_status)
    end
  end

  describe "user permissions" do
    let!(:requester_one) { create(:user, :regular_user, name: "Rita Requester", booking_approval: false) }
    let!(:requester_two) { create(:user, :regular_user, name: "Rex Requester", booking_approval: false) }

    before do
      [requester_one, requester_two].each do |u|
        UserBookingApproval.create!(user: u, identity: "Other", approved: false, comments: "need access", date: Date.today)
      end
    end

    it "ticks every request with the header box and approves them together", js: true, skip_bullet: true do
      open_admin_panel
      find("#userRequestSelectAll").check
      expect(page).to have_checked_field(class: "user-request-select", count: 2)

      find("button[form='bulkApproveAccessForm']").click
      expect_flash("All selected access requests approved successfully.")
      expect(requester_one.reload.booking_approval).to be(true)
      expect(requester_two.reload.booking_approval).to be(true)
    end

    it "approves one request with the button in its row", js: true, skip_bullet: true do
      open_admin_panel
      find("button[form='approve-access-#{requester_one.user_booking_approvals.first.id}']").click

      expect_flash("Access request approved successfully.")
      expect(requester_one.reload.booking_approval).to be(true)
      expect(requester_two.reload.booking_approval).to be(false)
    end

    it "declines one request with the reason typed in its row", js: true, skip_bullet: true do
      open_admin_panel
      fill_in "Reason for declining Rex Requester (optional)", with: "Not a GNG student", enable_aria_label: true
      click_button "Decline Rex Requester", enable_aria_label: true

      expect_flash("Access request declined successfully.")
      expect(requester_two.user_booking_approvals.first)
        .to have_attributes(status: "declined", reason: "Not a GNG student", decided_by_id: admin.id)
      expect(requester_one.user_booking_approvals.first.status).to eq("pending")
    end

    it "revokes an approved user with the reason typed in their row", js: true, skip_bullet: true do
      requester_one.approve_booking_access(by: admin)
      open_admin_panel
      fill_in "Reason for revoking Rita Requester's access (optional)", with: "Misused the room", enable_aria_label: true
      click_button "Revoke"

      expect_flash("Booking access revoked successfully.")
      expect(requester_one.user_booking_approvals.first).to have_attributes(status: "revoked", reason: "Misused the room")
      expect(requester_one.reload.booking_approval).to be(false)
    end

    it "clears every request box again", js: true, skip_bullet: true do
      open_admin_panel
      find("#userRequestSelectAll").check
      find("#userRequestSelectAll").uncheck

      expect(page).to have_unchecked_field(class: "user-request-select", count: 2)
    end

    it "finds users by name in the search box and grants the chosen one access", js: true, skip_bullet: true do
      open_admin_panel
      tom_select "Rita Requester", from: "user_booking_select", search: "Rita"
      click_button "Permit Access"

      expect_flash("Access granted successfully.")
      expect(requester_one.reload.booking_approval).to be(true)
    end

    it "asks for the minimum number of characters instead of searching for a shorter text", js: true, skip_bullet: true do
      open_admin_panel
      find("#user_booking_select + .ts-wrapper .ts-control input").send_keys("R")

      expect(page).to have_css(".ts-dropdown .no-results", text: "Type at least 2 characters to search for a person.")
      expect(page).to have_no_css(".ts-dropdown .option")
    end

    it "says so when the person search is refused", js: true, skip_bullet: true, js_errors: :allow do
      open_admin_panel
      allow_any_instance_of(SubSpaceBookingController).to receive(:user_picker_rows).and_raise(ActiveRecord::RecordNotFound)
      find("#user_booking_select + .ts-wrapper .ts-control input").send_keys("Rita")

      expect(page).to have_css(".toast", text: "The request failed")
      expect(page).to have_no_css(".ts-dropdown .option")
    end

    it "stops listing people once the text is cut back below the minimum", js: true, skip_bullet: true do
      open_admin_panel
      input = find("#user_booking_select + .ts-wrapper .ts-control input")
      input.send_keys("Ri")
      expect(page).to have_css(".ts-dropdown .option", text: "Rita Requester")

      input.send_keys(:backspace)
      expect(page).to have_no_css(".ts-dropdown .option")
      expect(page).to have_css(".ts-dropdown .no-results", text: "Type at least 2 characters")

      input.send_keys(:backspace)
      expect(page).to have_no_css(".ts-dropdown .option")
    end

    # Replaces the lookup request in the page: every call is recorded and held until the spec answers it. The picker
    # waits a moment after a key before it asks, so a slow moment between two keys adds a lookup for the text in
    # between: the calls are told apart by their text, never by their number.
    def hold_user_lookups
      page.execute_script(<<~JS)
        window.heldLookups = [];
        window.fetch = (url) => new Promise((resolve) => {
          window.heldLookups.push({ text: new URL(url, window.location).searchParams.get("query"), resolve });
        });
      JS
    end

    # The lookups sent for exactly this text.
    def held_lookups(text)
      page.evaluate_script("window.heldLookups.filter((lookup) => lookup.text === arguments[0]).length", text)
    end

    # Answers the latest lookup of this text.
    def answer_lookup(text, status, people)
      page.execute_script(<<~JS, text, status, people)
        const [text, status, people] = arguments;
        const lookup = window.heldLookups.findLast((held) => held.text === text);
        lookup.resolve(new Response(JSON.stringify(people), { status }));
      JS
    end

    it "lists nothing from a failed lookup and looks the same text up again when it is typed again", js: true, skip_bullet: true do
      open_admin_panel
      hold_user_lookups
      input = find("#user_booking_select + .ts-wrapper .ts-control input")
      input.send_keys("Rit")
      wait_until("lookup not sent") { held_lookups("Rit") == 1 }
      answer_lookup("Rit", 500, [{ id: requester_one.id, name: "Rita Requester" }])
      expect(page).to have_no_css(".ts-dropdown .option")

      input.send_keys(:backspace)
      input.send_keys("t")
      wait_until("lookup not sent again") { held_lookups("Rit") == 2 }
      answer_lookup("Rit", 200, [{ id: requester_one.id, name: "Rita Requester" }])
      expect(page).to have_css(".ts-dropdown .option", text: "Rita Requester")
    end

    # What the person sees; the acceptance check on the answer itself is pinned in the Vitest picker tests.
    it "never shows people from a late answer to earlier text", js: true, skip_bullet: true do
      open_admin_panel
      hold_user_lookups
      input = find("#user_booking_select + .ts-wrapper .ts-control input")
      input.send_keys("Rit")
      wait_until("first lookup not sent") { held_lookups("Rit") == 1 }
      input.send_keys("a")
      wait_until("second lookup not sent") { held_lookups("Rita") == 1 }

      answer_lookup("Rit", 200, [{ id: requester_two.id, name: "Rex Requester" }])
      expect(page).to have_no_css(".ts-dropdown .option", text: "Rex Requester")
      answer_lookup("Rita", 200, [{ id: requester_one.id, name: "Rita Requester" }])
      expect(page).to have_css(".ts-dropdown .option", text: "Rita Requester")
      expect(page).to have_no_css(".ts-dropdown .option", text: "Rex Requester")
    end

    it "lists a person whose username, not name, matches the text", js: true, skip_bullet: true do
      requester_one.update!(username: "quokka42")
      open_admin_panel
      tom_select "Rita Requester", from: "user_booking_select", search: "quokka"
      click_button "Permit Access"

      expect_flash("Access granted successfully.")
      expect(requester_one.reload.booking_approval).to be(true)
    end

    it "shows nothing for an empty search", js: true, skip_bullet: true do
      open_admin_panel
      find("#user_booking_select + .ts-wrapper .ts-control input").send_keys("Zzzzz")

      expect(page).to have_no_css(".ts-dropdown .option", text: "Rita Requester")
    end
  end
end
