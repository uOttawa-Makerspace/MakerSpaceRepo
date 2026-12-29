# frozen_string_literal: true

require "rails_helper"

# A linked calendar that cannot be read is named where an admin looks at a person: a sign in the sidebar, a note in
# the event dialog's staff list and, in the new look, the last line of the away lists.
RSpec.describe "The admin calendar and a linked calendar it cannot read", type: :system, skip_bullet: true do
  include_context "with the calendar of a space"
  include SpacesSpecHelpers

  let!(:dana) { staff_with("Dana Doe", "#cc3300") }
  let!(:eli) { staff_with("Eli Young", "#0033cc") }
  let(:link) { "https://calendar.example.test/dana-secret.ics" }
  let(:hours_link) { "https://calendar.example.test/room-secret.ics" }
  let(:empty) { ics_document }
  let!(:room) { create(:staff_needed_calendar, space: space, calendar_url: hours_link, name: "Room bookings") }

  before do
    StaffExternalUnavailability.create!(user: dana, ics_url: link)
    away(eli, 9, 12)
    @answer = nil
    allow(IcsFetcher).to receive(:get) { @answer }
  end

  def sign(kind, id) = "[data-admin-calendar-target='unreadable#{kind}'][data-id='#{id}']"

  # Dana's and the room's, and never Eli's, who has no linked calendar.
  def expect_signs(state)
    { sign("Staff", dana.id) => state, sign("Calendar", room.feed_id) => state, sign("Staff", eli.id) => :hidden }
      .each { |selector, visibility| expect(page).to have_css(selector, visible: visibility) }
  end

  it "shows the signs, says why on focus, and takes them away when a later answer is fine" do
    open_calendar
    expect_signs(:visible)

    find(sign("Staff", dana.id)).execute_script("this.focus()")
    expect(page).to have_css(".tooltip", text: "A linked calendar of theirs cannot be read.")
    press_key(:tab)
    expect(page).to have_no_css(".tooltip", text: "A linked calendar of theirs cannot be read.")

    @answer = empty
    find("#calendar .fc-next-button").click

    expect_signs(:hidden)
  end

  # The pointer rests on the sign while the next week is asked for by script: the browser then sends the sign no
  # "mouseleave" when it goes.
  it "closes the tooltip of a sign it takes away" do
    open_calendar
    wait_for_page_settled
    find(sign("Staff", dana.id)).hover
    expect(page).to have_css(".tooltip.show")

    @answer = empty
    page.execute_script("document.querySelector('#calendar .fc-next-button').click()")

    expect(page).to have_css(sign("Staff", dana.id), visible: :hidden)
    expect(page).to have_no_css(".tooltip")
  end

  it "names the person in the event dialog's staff list" do
    open_calendar
    find("#addEventButton").click
    expect(page).to have_css("#eventModal.show #staff_select[data-ranked]", visible: :all)
    # the dialog takes the focus when it has faded in, which would close a list opened before
    expect(page).to have_css("#eventModal:focus")
    find("#eventModal .ts-control").click

    expect(page).to have_css(".ts-dropdown .option", text: "Dana Doe (a linked calendar cannot be read)")
    expect(page).to have_css(".ts-dropdown .option", text: "Eli Young")
    expect(page).to have_no_css(".ts-dropdown .option", text: "Eli Young (a linked")
  end

  # A week inside a month that failed to load: FullCalendar holds it as fetched, so the page asks again.
  it "asks a feed that failed again at the next change of view" do
    open_calendar
    page.execute_script(<<~JS)
      window.realFetch = window.fetch;
      window.fetch = (url, options) =>
        String(url).includes("unavailabilities_json") ? Promise.reject(new TypeError("offline")) : window.realFetch(url, options);
    JS
    find("#calendar .fc-dayGridMonth-button").click
    expect(page).to have_text("Unavailabilities could not be loaded.")

    page.execute_script("window.fetch = window.realFetch")
    find("#calendar .fc-timeGridWeek-button").click

    expect(page).to have_no_text("Unavailabilities could not be loaded.")
  end

  it "fits a phone" do
    page.current_window.resize_to(390, 844)
    open_calendar
    expect(page).to have_css(sign("Staff", dana.id))

    expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= 390
  end

  it "gives the sign room for a finger, its own, on a phone" do
    page.current_window.resize_to(390, 844)
    open_calendar

    width, height, own = find(sign("Staff", dana.id)).evaluate_script(<<~JS)
      (() => {
        this.scrollIntoView({ block: "center", behavior: "instant" });
        const r = this.getBoundingClientRect();
        const corners = [r.left + 1, r.right - 1].flatMap((x) => [[x, r.top + 1], [x, r.bottom - 1]]);
        return [r.width, r.height, corners.every(([x, y]) => this.contains(document.elementFromPoint(x, y)))];
      })()
    JS

    expect([width, height].min).to be >= 24
    expect(own).to be(true)
  end

  it "ticks the box from the empty part of a person's row, with and without the sign" do
    page.current_window.resize_to(390, 844)
    open_calendar
    expect(page).to have_css(sign("Staff", dana.id))

    [dana, eli].each do |user|
      x, y = find("label[for='checkbox-#{user.id}']").evaluate_script(<<~JS)
        (() => {
          this.scrollIntoView({ block: "center", behavior: "instant" });
          const name = this.parentElement.getBoundingClientRect();
          const taken = [...this.parentElement.children].map((part) => part.getBoundingClientRect().right);
          const label = this.getBoundingClientRect();
          return [(Math.max(...taken) + name.right) / 2, label.top + label.height / 2];
        })()
      JS
      page.driver.browser.action.move_to_location(x.round, y.round).click.perform

      expect(page).to have_field("checkbox-#{user.id}", checked: false)
    end
  end

  # At 768 px the sidebar is a quarter of the window.
  it "breaks no ordinary word of a name in a narrow sidebar, and keeps the hours in it" do
    fay = staff_with("Fay Young", "#117733")
    shift("Front desk", 9, eli, hours: 3)
    page.current_window.resize_to(768, 1024)
    open_calendar
    expect(page).to have_css(".user-hours[data-user-id='#{eli.id}']", exact_text: "3 hrs")

    { eli => ["Young"], fay => %w[Young unavailabilities)] }.each do |user, words|
      lines, inside = find("label[for='checkbox-#{user.id}']").evaluate_script(<<~JS, words)
        (() => {
          const text = this.firstChild;
          const lines = arguments[0].map((word) => {
            const range = document.createRange();
            range.setStart(text, text.data.indexOf(word));
            range.setEnd(text, text.data.indexOf(word) + word.length);
            return range.getClientRects().length;
          });
          const hours = this.closest(".m-2").querySelector(".user-hours").getBoundingClientRect();
          return [lines, hours.right <= this.closest(".col-md-3").getBoundingClientRect().right];
        })()
      JS

      expect(lines).to eq([1] * words.size), "#{user.name}: #{lines}"
      expect(inside).to be(true)
    end
  end

  it "wraps a long name of an imported calendar, and keeps its sign in the sidebar" do
    room.update!(name: "Makerspace_Training_Room_Bookings_Winter_2027")
    page.current_window.resize_to(1280, 900)
    open_calendar
    expect(page).to have_css(sign("Calendar", room.feed_id))

    inside = find(sign("Calendar", room.feed_id)).evaluate_script(<<~JS)
      (() => {
        const column = this.closest(".col-md-3").getBoundingClientRect().right;
        const label = this.closest(".m-2").querySelector("label").getBoundingClientRect();
        return [label.right <= column, this.getBoundingClientRect().right <= column];
      })()
    JS

    expect(inside).to eq([true, true])
  end

  it "makes no row higher with the sign on a wide screen" do
    page.current_window.resize_to(1280, 900)
    open_calendar
    expect(page).to have_css(sign("Staff", dana.id))

    heights = [dana, eli].map do |user|
      find("label[for='checkbox-#{user.id}']").evaluate_script("this.closest('.m-2').offsetHeight")
    end

    expect(heights.first).to eq(heights.last)
  end

  it "wraps a long name and keeps the hours in view on a phone" do
    dana.update!(name: "Dana#{'bartholomew' * 4}") # one word, as long as a name may be
    page.current_window.resize_to(390, 844)
    open_calendar
    expect(page).to have_css(sign("Staff", dana.id))

    inside, box_width = find("#checkbox-#{dana.id}").evaluate_script(<<~JS)
      (() => {
        const row = this.closest(".d-flex");
        const hours = row.querySelector(".user-hours").getBoundingClientRect();
        const list = document.getElementById("checkbox_container").getBoundingClientRect();
        const edge = Math.min(list.right, document.documentElement.clientWidth);
        const label = row.querySelector(`label[for="${this.id}"]`).getBoundingClientRect();
        return [hours.right <= edge && label.right <= edge, this.getBoundingClientRect().width];
      })()
    JS

    expect(inside).to be(true)
    expect(box_width).to eq(20)
    expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= 390
  end

  context "with the new look" do
    before { NewLook.new(:calendar).choose(admin, true) }

    let(:line) { "Not counted: Dana Doe, who has a linked calendar that cannot be read." }

    def open_the_list
      tuesday.find(".away-button").send_keys(:enter)
      expect(page).to have_css(".away-list:popover-open")
    end

    it "ends the away lists with who is not counted, from the keyboard" do
      open_calendar
      open_the_list

      expect(page).to have_css(".away-list:popover-open .away-not-counted:last-child", text: line)
      list = find(".away-list:popover-open")
      expect(list).to have_css("##{list['aria-describedby']}", text: line)
    end

    %w[light dark].each do |theme|
      it "passes the accessibility rules with the signs and an open list in the #{theme} theme" do
        open_calendar
        reload_in_theme(theme)
        wait_for_admin_calendar_scripts
        expect_signs(:visible)
        open_the_list
        expect(page).to have_css(".away-not-counted", text: line)
        wait_for_page_settled

        ["#checkbox_container", ".away-list:popover-open"].each do |part|
          expect(page).to be_axe_clean.within(part).according_to(*AxeAudit::TAGS)
        end
      end
    end
  end
end
