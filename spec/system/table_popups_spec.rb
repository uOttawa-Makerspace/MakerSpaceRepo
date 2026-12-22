# frozen_string_literal: true

require "rails_helper"

# The popups that show on hover in the training session tables, inside TableComponent's box.
RSpec.describe "Popups in a table that can scroll", type: :system do
  let(:space) { create(:space, name: "Makerspace") }
  let(:admin) { create(:user, :admin, name: "Alex Admin", space_id: space.id) }
  let(:training) { create(:training, name_en: "Introduction to Additive Manufacturing", spaces: [space]) }
  # The email is fixed too: it sets how wide the columns are, and so which side of the name has room for a popup.
  let(:member) do
    create(:user, :regular_user, name: "Priyadarshini Venkataraghavan", email: "priyadarshini.v@uottawa.ca")
  end
  let(:session) { create(:training_session, user: admin, space: space, training: training, level: "Beginner") }

  before do
    # Enough users that the popup listing them reaches below the table's last row. Short fixed names, so
    # its height, which decides whether it fits the window, is the same on every run.
    others = Array.new(15) { |i| create(:user, :regular_user, name: "Member #{i}") }
    session.users << member << others
    create(:certification, user_id: member.id, training_session: session, training: training)
    LabSession.create!(user: member, space: space, sign_in_time: 1.hour.ago, sign_out_time: 5.hours.from_now)
    log_in_as(admin)
  end

  # Below 1200px, where the box scrolls a table wider than it.
  def narrow
    page.current_window.resize_to(1024, 800)
    wait_until("1024px wide") { page.evaluate_script("window.innerWidth") == 1024 }
    yield
  ensure
    page.current_window.resize_to(*SYSTEM_WINDOW_SIZE)
  end

  def wide = yield

  def open_page(path)
    visit path
    wait_for_built_page
    page.execute_script("document.documentElement.style.scrollBehavior = 'auto'")
  end

  def box_scrolls_down?
    page.evaluate_script(<<~JS)
      (function (box) { return box.scrollHeight > box.clientHeight; })(document.querySelector(".table-scroll"))
    JS
  end

  def hover(trigger)
    target = find(trigger, match: :first)
    scroll_to(target, align: :center)
    target.hover
  end

  # Whether the popup's last line is what a pointer would hit there: not cut off by the box.
  def popup_whole?(popup)
    page.evaluate_script(<<~JS, find(popup, match: :first))
      (function (popup) {
        var r = popup.getBoundingClientRect();
        return popup.contains(document.elementFromPoint(r.x + r.width / 2, r.bottom - 4));
      })(arguments[0])
    JS
  end

  { "certifications of the users inside" => [:new_staff_training_session_path, ".cert-name", "#cert-details"],
    "users of a past session" => [:staff_training_sessions_path, ".users-count", "#sesh-users"] }
    .each do |what, (path, trigger, popup)|
    it "gives the #{what} no room to scroll to until hovered" do
      narrow do
        open_page(public_send(path))

        expect(page).to have_css(popup, visible: :hidden)
        expect(box_scrolls_down?).to be(false)
        hover(trigger)
        expect(page).to have_css(popup, visible: :visible)
      end
    end
  end

  # How far right of its name the popup starts: a pointer crossing a gap loses the popup.
  def gap_beside(trigger, popup)
    page.evaluate_script(<<~JS, find(trigger, match: :first), find(popup, match: :first))
      arguments[1].getBoundingClientRect().left - arguments[0].getBoundingClientRect().right
    JS
  end

  def press_tab = page.driver.browser.action.send_keys(:tab).perform

  # Puts the focus just before the trigger and presses Tab, so the browser counts it as keyboard focus.
  def tab_to(trigger, align: :center)
    target = find(trigger, match: :first)
    scroll_to(target, align: align)
    page.execute_script(<<~JS, target)
      var mark = document.createElement("span");
      mark.tabIndex = 0;
      arguments[0].before(mark);
      mark.focus({ preventScroll: true });
    JS
    press_tab
  end

  it "shows a popup of the last row whole, beside its name, to the pointer" do
    narrow do
      open_page(new_staff_training_session_path)
      hover(".cert-name")

      wait_until("the popup is cut off") { popup_whole?("#cert-details") }
      expect(gap_beside(".cert-name", "#cert-details")).to be_between(-1, 1)
      expect(box_scrolls_down?).to be(false)
    end
  end

  it "shows the next name's popup when the pointer goes straight down to it" do
    laser = create(:training, name_en: "Laser Cutting and Engraving Safety", spaces: [space])
    second = create(:training_session, user: admin, space: space, training: laser, level: "Beginner")
    create(:certification, user_id: member.id, training_session: second, training: laser)

    narrow do
      open_page(new_staff_training_session_path)
      first_name, next_name = all(".cert-name", count: 2).to_a
      scroll_to(first_name, align: :center)
      first_name.hover
      expect(first_name).to have_css("#cert-details", visible: :visible)
      next_name.hover

      expect(next_name).to have_css("#cert-details", visible: :visible)
      expect(first_name).to have_css("#cert-details", visible: :hidden)
    end
  end

  it "shows the same popup, whole, to the keyboard, and hides it when the focus moves on" do
    narrow do
      open_page(new_staff_training_session_path)
      tab_to(".cert-name")

      wait_until("the popup is cut off") { popup_whole?("#cert-details") }
      page.execute_script("document.activeElement.blur()")
      expect(page).to have_css("#cert-details", visible: :hidden)
    end
  end

  it "shows the users of a session to the keyboard too, and Tab goes on to their links" do
    narrow do
      open_page(staff_training_sessions_path)
      expect(page).to have_css("#sesh-users", visible: :hidden)
      tab_to(".users-count", align: :top)
      wait_until("the popup is cut off") { popup_whole?("#sesh-users") }
      press_tab

      expect(page.evaluate_script("document.activeElement.closest('#sesh-users') !== null")).to be(true)
      expect(page).to have_css("#sesh-users", visible: :visible)
    end
  end

  { "certifications" => [:new_staff_training_session_path, ".cert-name", "#cert-details"],
    "users of a session" => [:staff_training_sessions_path, ".users-count", "#sesh-users"] }
    .each do |what, (path, trigger, popup)|
    { "in a box that scrolls" => :narrow, "on a wide screen" => :wide }.each do |where, width|
      it "closes the clicked popup of the #{what} when the pointer leaves, #{where}" do
        public_send(width) do
          open_page(public_send(path))
          hover(trigger)
          find(trigger, match: :first).click
          expect(page).to have_css(popup, visible: :visible)
          find("h2", match: :first).hover

          expect(page).to have_css(popup, visible: :hidden)
        end
      end
    end
  end

  # A key pressed after a click makes the browser treat the focus as the keyboard's, so the popup comes back.
  it "shows the popup of a clicked name whole when a key brings it back" do
    narrow do
      open_page(new_staff_training_session_path)
      hover(".cert-name")
      find(".cert-name", match: :first).click
      find("th", match: :first).hover
      expect(page).to have_css("#cert-details", visible: :hidden)
      page.driver.browser.action.send_keys(:down).perform

      expect(page).to have_css("#cert-details", visible: :visible)
      wait_until("the popup is cut off") { popup_whole?("#cert-details") }
      expect(box_scrolls_down?).to be(false)
    end
  end

  it "keeps a clicked name's popup whole while Tab moves on under a resting pointer" do
    narrow do
      open_page(new_staff_training_session_path)
      hover(".cert-name")
      find(".cert-name", match: :first).click
      press_tab

      expect(page.evaluate_script("document.activeElement.matches('.cert-name')")).to be(false)
      expect(popup_whole?("#cert-details")).to be(true)
    end
  end

  it "leaves the popup where the stylesheet puts it from 1200px" do
    open_page(new_staff_training_session_path)
    hover(".cert-name")

    expect(page).to have_css("#cert-details", visible: :visible)
    expect(page).to have_no_css("#cert-details[data-popper-placement]", visible: :all)
  end
end
