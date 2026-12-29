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

  # The page's own rows: without its live subscription the page never loads its tables again. Rows that
  # live updates put on the page are in staff_dashboard_update_while_open_spec.rb.
  before do
    LabSession.sign_in(member, space)
    # the cable server creates the channel instance
    allow_any_instance_of(Turbo::StreamsChannel).to receive(:subscribed) { |channel| channel.send(:reject) }
  end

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
