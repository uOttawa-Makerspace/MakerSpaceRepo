# frozen_string_literal: true

require "rails_helper"

# Staff link an unlinked card to a signed-in user who has none from the user's row on the
# staff dashboard, as they can from the user's profile page.
RSpec.describe "Linking a card from the staff dashboard", type: :system do
  let(:space) { create(:space, name: "Makerspace") }
  let(:staff) { create(:user, :staff, space: space) }
  let(:member) { create(:user, :regular_user, name: "Cardless Member") }
  let(:reader) { create(:pi_reader, space: space) }
  let!(:card) { create(:rfid, user: nil, mac_address: reader.pi_mac_address) }

  before { LabSession.sign_in(member, space) }

  # The highest point of the open menu, counting a pointer drawn above it, against the bottom of its button.
  def open_menu_top_and_button_bottom(button_id)
    page.evaluate_script(<<~JS, button_id)
      (() => {
        const button = document.getElementById(arguments[0]);
        const menu = document.querySelector(`[aria-labelledby="${arguments[0]}"]`);
        const pointer = getComputedStyle(menu, "::before");
        const menuTop = menu.getBoundingClientRect().top;
        const top = pointer.content === "none" || pointer.display === "none" ? menuTop : menuTop + parseFloat(pointer.top);
        return [top, button.getBoundingClientRect().bottom];
      })()
    JS
  end

  it "opens the menu below its button without covering it" do
    log_in_as(staff, to: staff_dashboard_index_path(locale: "en"))
    button_id = "unlinked_card_menu_#{member.id}"
    find("##{button_id}").click
    expect(page).to have_css("[aria-labelledby='#{button_id}'].show[data-popper-placement='bottom-start']")

    menu_top, button_bottom = open_menu_top_and_button_bottom(button_id)
    expect(menu_top).to be >= button_bottom
  end

  # A broadcast row is rendered away from any request, so the token in its form belongs to no
  # session: the link must still go through, with the page's own token.
  it "links a card from a row that a live table update put on the page" do
    table_refreshes = Queue.new
    callback = lambda do |*, payload|
      refresh = payload[:controller] == "StaffDashboardController" && payload[:action] == "refresh_tables"
      table_refreshes << true if refresh
    end
    ActiveSupport::Notifications.subscribed(callback, "process_action.action_controller") do
      log_in_as(staff, to: staff_dashboard_index_path(locale: "en"))
      # the page asks for its tables once its live subscription is confirmed
      wait_until("the dashboard never subscribed to its live tables") { !table_refreshes.empty? }
    end
    # someone who arrives after the page loaded its tables shows up only through the broadcast,
    # which replaces the whole table, the member's row included
    newcomer = create(:user, :regular_user, name: "Broadcast Newcomer")
    LabSession.sign_in(newcomer, space)
    StaffDashboardChannel.broadcast_table_updates(space.id)

    expect(page).to have_css("#signed-in-table", text: "Broadcast Newcomer")
    row = "#signed-in-table tr[data-user-id='#{member.id}']"
    within(row) { click_on "RFID card not set" }
    find("#{row} .dropdown-menu.show button.dropdown-item", text: /\ATapped at Makerspace /).click

    expect(page).to have_content("RFID linked successfully")
    expect(card.reload.user_id).to eq(member.id)
  end

  it "links the chosen card to the user and drops the menu from their row" do
    log_in_as(staff, to: staff_dashboard_index_path(locale: "en"))
    row = "#signed-in-table tr[data-user-id='#{member.id}']"
    expect(page).to have_css(row, text: "Cardless Member")

    within(row) { click_on "RFID card not set" }
    find("#{row} .dropdown-menu.show button.dropdown-item", text: /\ATapped at Makerspace /).click

    expect(page).to have_content("RFID linked successfully")
    expect(page).to have_css(row, text: "Cardless Member")
    expect(page).to have_no_css("#{row} [data-bs-toggle='dropdown']")
    expect(card.reload.user_id).to eq(member.id)
  end
end
