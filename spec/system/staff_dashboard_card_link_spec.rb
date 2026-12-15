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
