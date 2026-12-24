# frozen_string_literal: true

require "rails_helper"

# The "Publish drafts" and "Delete drafts" menus of the admin calendar: they say how many drafts they will act on,
# and how many of those are not on screen (admin_calendar_controller.js).
RSpec.describe "Admin calendar: what the draft buttons say", type: :system do
  include ActiveSupport::Testing::TimeHelpers

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }
  let(:eastern) { Time.zone }

  before { create(:staff_space, user: admin, space: space) }

  around { |ex| travel_to(Time.zone.local(2027, 3, 16, 12)) { ex.run } }

  def draft_at(title, day, type: "meeting", **attrs)
    start = eastern.local(2027, 3, day, 10)
    create(:event, :draft, space: space, title: title, event_type: type,
                           start_time: start, end_time: start + 1.hour, **attrs)
  end

  def repeating_draft
    draft_at("Repeating", 18, recurrence_rule: "DTSTART:20270318T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=TH")
  end

  # Opens the calendar and waits for the events named to be drawn: a draft not drawn yet is not on screen.
  def open_admin_calendar(query = "", locale: nil, drawn: ["Live"])
    log_in_as(admin, to: "#{admin_calendar_index_path(date: CalendarJsHelpers::WEEK_DAY, locale: locale)}#{query}")
    wait_for_admin_calendar_scripts
    drawn.each { |title| expect(page).to have_css(".fc-event", text: title) }
  end

  def expect_question(button, text)
    expect(page).to have_css("#{button} ~ .dropdown-menu.show [data-question]", exact_text: text)
  end

  def close_menu
    find("h1").click
    expect(page).to have_no_css(".dropdown-menu.show")
  end

  # A published meeting, a repeating draft and a draft of another week, none of which "Delete drafts" acts on.
  let!(:published) do
    create(:event, space: space, title: "Live", event_type: "meeting", draft: false,
                   start_time: eastern.local(2027, 3, 17, 13), end_time: eastern.local(2027, 3, 17, 14))
  end
  let!(:later) { draft_at("Later", 30) }

  def drafts_left = Event.where(space: space, draft: true).pluck(:title)

  describe "publishing" do
    let(:button) { "#publish_drafts_button" }

    it "counts and publishes the drafts, repeating ones included", js: true, skip_bullet: true do
      draft_at("Shown", 17)
      repeating_draft
      open_admin_calendar(drawn: %w[Shown Repeating])

      find(button).click
      expect_question(button, "Publish 2 drafts?")
      click_button "Confirm Publish"

      expect_flash("2 event(s) published.")
      expect(drafts_left).to contain_exactly("Later")
    end

    it "says how many the filters hide, and publishes those too", js: true, skip_bullet: true do
      draft_at("Shown", 17)
      draft_at("Hidden", 18, type: "shift")
      open_admin_calendar("&hidden_events=shift", drawn: %w[Shown])

      find(button).click
      expect_question(button, "Publish 2 drafts? 1 draft is not on screen and is included.")
      click_button "Confirm Publish"

      expect_flash("2 event(s) published.")
      expect(drafts_left).to contain_exactly("Later")
    end

    # A week without its weekends ends on Friday, so its Saturday is neither counted nor published.
    it "leaves the Saturday of a week shown without weekends alone", js: true, skip_bullet: true do
      draft_at("Shown", 17)
      draft_at("Weekend", 20)
      open_admin_calendar(drawn: %w[Shown Weekend])

      find(".fc-toggleWeekends-button").click
      expect(page).to have_css("th.fc-col-header-cell[data-date]", count: 5)
      find(button).click
      expect_question(button, "Publish 1 draft?")
      click_button "Confirm Publish"

      expect_flash("1 event(s) published.")
      expect(drafts_left).to contain_exactly("Weekend", "Later")
    end

    it "counts a weekend inside a month shown without weekends as hidden", js: true, skip_bullet: true do
      draft_at("Weekend", 20)
      open_admin_calendar(drawn: %w[Weekend])

      find(".fc-dayGridMonth-button").click
      find(".fc-toggleWeekends-button").click
      find(button).click
      expect_question(button, "Publish 2 drafts? 1 draft is not on screen and is included.")
      click_button "Confirm Publish"

      expect_flash("2 event(s) published.")
      expect(drafts_left).to be_empty
    end

    it "changes nothing when the menu is closed", js: true, skip_bullet: true do
      draft_at("Shown", 17)
      open_admin_calendar(drawn: %w[Shown])

      find(button).click
      expect_question(button, "Publish 1 draft?")
      close_menu

      expect(page).to have_no_css("#flash", text: "published")
      expect(drafts_left).to contain_exactly("Shown", "Later")
    end

    it "says there is nothing to publish instead of asking", js: true, skip_bullet: true do
      open_admin_calendar

      find(button).click
      expect_question(button, "No drafts start in the dates shown. " \
                              "To publish a repeating draft, go to the date it starts on.")
      expect(page).to have_no_button("Confirm Publish")
    end
  end

  describe "a draft the calendar does not draw" do
    let(:button) { "#publish_drafts_button" }
    let(:question) { "Publish 2 drafts? 1 draft is not on screen and is included." }

    it "is counted as not on screen when it is later than the week view shows", js: true, skip_bullet: true do
      draft_at("Shown", 17)
      create(:event, :draft, space: space, title: "Late", event_type: "meeting",
                             start_time: eastern.local(2027, 3, 18, 22, 30),
                             end_time: eastern.local(2027, 3, 18, 23, 30))
      open_admin_calendar(drawn: %w[Shown])

      find(button).click
      expect_question(button, question)
    end

    it "is counted as not on screen when it was added after the page was opened", js: true, skip_bullet: true do
      draft_at("Shown", 17)
      open_admin_calendar(drawn: %w[Shown])
      draft_at("Added elsewhere", 18)

      find(button).click
      expect_question(button, question)
    end

    # js_errors: :allow, Chrome logs the 400 of the feed as an error.
    it "is counted as not on screen when the feed fails", js: true, skip_bullet: true, js_errors: :allow do
      allow(CalendarWindow).to receive(:from_params).and_raise(CalendarWindow::Invalid, "unreadable")
      draft_at("Unloaded", 17)
      open_admin_calendar(drawn: [])

      find(button).click
      expect_question(button, "Publish 1 draft? 1 draft is not on screen and is included.")
    end
  end

  # The page's later requests for the events feed wait until release_events_feed; the body is marked when the
  # drafts have been counted.
  def hold_events_feed
    page.execute_script(<<~JS)
      const fetchNow = window.fetch;
      const released = new Promise((resolve) => (window.releaseEventsFeed = resolve));
      window.fetch = async (url, ...rest) => {
        if (String(url).startsWith("/admin/events/json/")) await released;
        const response = await fetchNow(url, ...rest);
        if (String(url).startsWith("/admin/events/drafts/")) document.body.dataset.draftsCounted = "true";
        return response;
      };
    JS
  end

  def release_events_feed = page.execute_script("window.releaseEventsFeed()")

  describe "deleting" do
    let(:button) { "#delete_drafts_button" }
    before { repeating_draft }

    it "counts and deletes the drafts, leaving repeating ones out", js: true, skip_bullet: true do
      draft_at("First", 17)
      draft_at("Second", 19)
      open_admin_calendar(drawn: %w[First Second])

      find(button).click
      expect_question(button, "Delete 2 drafts?")
      click_button "Confirm Delete"

      expect_flash("2 draft event(s) deleted.")
      expect(drafts_left).to contain_exactly("Repeating", "Later")
    end

    it "says how many the filters hide, and deletes those too", js: true, skip_bullet: true do
      draft_at("Shown", 17)
      hidden = draft_at("Hidden", 19)
      create(:event_assignment, event: hidden, user: admin)
      open_admin_calendar("&hidden_staff_events=#{admin.id}", drawn: %w[Shown])

      find(button).click
      expect_question(button, "Delete 2 drafts? 1 draft is not on screen and is included.")
      click_button "Confirm Delete"

      expect_flash("2 draft event(s) deleted.")
      expect(drafts_left).to contain_exactly("Repeating", "Later")
    end

    it "waits for the calendar to have loaded before it says how many are hidden", js: true, skip_bullet: true do
      draft_at("Shown", 17)
      draft_at("Hidden", 18, type: "shift")
      open_admin_calendar(drawn: %w[Shown Hidden])
      hold_events_feed

      # The week without its weekends is another range, and the shift stays drawn until that range has arrived.
      find(".fc-toggleWeekends-button").click
      uncheck "checkbox-shift", allow_label_click: true
      find(button).click
      expect(page).to have_css("body[data-drafts-counted]")
      expect_question(button, "Counting drafts…")
      expect(page).to have_no_button("Confirm Delete")

      release_events_feed
      expect_question(button, "Delete 2 drafts? 1 draft is not on screen and is included.")
      expect(page).to have_button("Confirm Delete")
    end

    it "changes nothing when the menu is closed", js: true, skip_bullet: true do
      draft_at("Shown", 17)
      open_admin_calendar(drawn: %w[Shown])

      find(button).click
      expect_question(button, "Delete 1 draft?")
      close_menu

      expect(page).to have_no_css("#flash", text: "deleted")
      expect(drafts_left).to contain_exactly("Shown", "Repeating", "Later")
    end

    it "says there is nothing to delete, though a repeating draft is shown", js: true, skip_bullet: true do
      open_admin_calendar

      find(button).click
      expect_question(button, "No drafts to delete start in the dates shown. " \
                              "Repeating drafts cannot be deleted here.")
      expect(page).to have_no_button("Confirm Delete")
    end
  end

  it "asks in French", js: true, skip_bullet: true do
    draft_at("Hidden", 17, type: "shift")
    draft_at("Shown", 18)
    open_admin_calendar("&hidden_events=shift", locale: :fr, drawn: %w[Shown])

    find("#publish_drafts_button").click
    expect_question("#publish_drafts_button",
                    "Publier 2 brouillons? 1 brouillon n'est pas à l'écran et sera inclus.")
    expect(page).to have_button("Confirmer la publication")
  end
end
