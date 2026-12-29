# frozen_string_literal: true

require "rails_helper"

# Every tap in or out of a space replaces the whole signed-in table on each open dashboard. An
# update that arrives while a staff member has a menu or a popup of that table open waits until it
# is closed.
RSpec.describe "Staff dashboard when a live update arrives while a menu or a popup is open", type: :system do
  let(:space) { create(:space, name: "Makerspace") }
  let(:staff) { create(:user, :staff, space: space) }
  let(:member) { create(:user, :regular_user, name: "Cardless Member", flagged: true, flag_message: "; Owes a key") }
  let(:reader) { create(:pi_reader, space: space) }
  let(:row) { "#signed-in-table tr[data-user-id='#{member.id}']" }
  let!(:card) { create(:rfid, user: nil, mac_address: reader.pi_mac_address) }

  # The page loads its tables once its live subscription is confirmed, and that load may still be on
  # its way. The first person can show through it or through their broadcast; the second person shows
  # only through theirs, the last update sent, so nothing is on its way once they show.
  before do
    LabSession.sign_in(member, space)
    log_in_as(staff, to: staff_dashboard_index_path(locale: "en"))
    expect(page).to have_css("turbo-cable-stream-source[connected]", visible: :all)
    ["First Arrival", "Second Arrival"].each do |name|
      arrive(name)
      expect(page).to have_css("#signed-in-table", text: name)
    end
    page.execute_script(<<~JS)
      window.tableUpdates = 0;
      document.addEventListener("turbo:before-stream-render", (event) => {
        if (event.target.getAttribute("target") === "signed-in-users") window.tableUpdates += 1;
      });
    JS
  end

  def arrive(name)
    LabSession.sign_in(create(:user, :regular_user, name: name), space)
    StaffDashboardChannel.broadcast_table_updates(space.id)
  end

  # Turbo announces an update and renders it, unless it is held back, on the next frame.
  def newcomer_arrives
    arrive("Newcomer")
    wait_until("the update never reached the page") { page.evaluate_script("window.tableUpdates").positive? }
    page.evaluate_async_script("requestAnimationFrame(() => requestAnimationFrame(arguments[0]))")
  end

  def open_card_menu
    within(row) { click_on "RFID card not set" }
    expect(page).to have_css("#{row} .dropdown-menu.show")
  end

  def choose_card
    find("#{row} .dropdown-menu.show button.dropdown-item", text: /\ATapped at Makerspace /).click
    expect(page).to have_content("RFID linked successfully")
  end

  def focused_id = page.evaluate_script("document.activeElement.id")

  it "keeps the card menu open, and shows the update once it is closed" do
    open_card_menu
    newcomer_arrives
    expect(page).to have_css("#{row} .dropdown-menu.show", text: "Tapped at Makerspace")
    expect(page).to have_no_css("#signed-in-table", text: "Newcomer")

    find("#{row} .dropdown-toggle").send_keys(:escape)
    expect(page).to have_css("#signed-in-table", text: "Newcomer")
    expect(page).to have_no_css("#{row} .dropdown-menu.show")
    expect(focused_id).to eq("unlinked_card_menu_#{member.id}")
  end

  it "links the card chosen from the menu while an update waits" do
    open_card_menu
    newcomer_arrives
    choose_card

    expect(card.reload.user_id).to eq(member.id)
    expect(page).to have_css("#signed-in-table", text: "Newcomer")
  end

  # A broadcast row is rendered away from any request, so the token in its form belongs to no
  # session: the link must still go through, with the page's own token.
  it "links a card from a row that a live update put on the page" do
    open_card_menu
    choose_card
    expect(card.reload.user_id).to eq(member.id)
  end

  it "does not scroll back to the button that has the focus" do
    page.execute_script("document.getElementById(arguments[0]).focus()", "see_flag_#{member.id}")
    page.execute_script("window.scrollTo({ top: document.body.scrollHeight, behavior: 'instant' })")
    scrolled = page.evaluate_script("window.scrollY")
    expect(page.evaluate_script("document.activeElement.getBoundingClientRect().bottom")).to be_negative

    newcomer_arrives
    expect(page).to have_css("#signed-in-table", text: "Newcomer")
    expect(focused_id).to eq("see_flag_#{member.id}")
    expect(page.evaluate_script("window.scrollY")).to be_within(100).of(scrolled)
  end

  it "keeps the flag popup open, and shows the update once it is closed" do
    within(row) { click_on "See Flag" }
    wait_for_modal_ready("#flag_message_#{member.id}")
    newcomer_arrives
    expect(page).to have_css("#flag_message_#{member.id}.show", text: "Owes a key")
    expect(page).to have_no_css("#signed-in-table", text: "Newcomer")

    within("#flag_message_#{member.id} .modal-footer") { click_on "Close" }
    expect(page).to have_css("#signed-in-table", text: "Newcomer")
    expect(page).to have_no_css(".modal-backdrop")
    expect(focused_id).to eq("see_flag_#{member.id}")
  end
end
