# frozen_string_literal: true

require "rails_helper"

# End-to-end spaces journey: an admin edits a space's contact info (including
# its opening-hours block) and the public contact and hours pages show the new details.
RSpec.describe "Journey: space contact info and hours", type: :system do
  let!(:admin) { create(:user, :admin) }
  let!(:space) { create(:space, name: "Hours Space") }
  let!(:info) do
    create(:contact_info, name: "Hours Space", space_id: space.id, email: "old@example.com",
                          address: "1 Old Road", phone_number: "613-000-0000", show_hours: true)
  end

  before do
    info.opening_hours.create!(target_en: "Old header", target_fr: "Ancien", closed_all_week: :open)
  end

  it "admin edits address, phone and the opening-hours block -> public contact page updates" do
    visit contact_path
    expect(page).to have_text("1 Old Road")
    audit_accessibility("contact page")

    as_actor(:admin) do
      log_in_as(admin, to: edit_admin_contact_info_path(info))
      expect(page).to have_css("h2", text: "Edit Contact Info")
      fill_in "contact_info_address", with: "99 New Street"
      fill_in "contact_info_phone_number", with: "613-555-0123"
      fill_in "contact_info_email", with: "hours@example.com"
      fill_in "contact_info_opening_hours_attributes_0_target_en", with: "Weekday hours"
      fill_in "contact_info_opening_hours_attributes_0_monday_opening", with: "09:00AM"
      fill_in "contact_info_opening_hours_attributes_0_monday_closing", with: "05:30PM"
      click_button "Edit Contact Info"
      expect_flash("Contact Info updated")
    end

    info.reload
    expect(info.address).to eq("99 New Street")
    expect(info.phone_number).to eq("613-555-0123")
    hour = info.opening_hours.first
    expect(hour.target_en).to eq("Weekday hours")
    expect(hour.monday_opening.strftime("%H:%M")).to eq("09:00")
    expect(hour.monday_closing.strftime("%H:%M")).to eq("17:30")

    visit contact_path
    expect(page).to have_text("99 New Street")
    expect(page).to have_text("613-555-0123")
    expect(page).to have_text("hours@example.com")
    expect(page).to have_no_text("1 Old Road")
    visit hours_path
    expect(page).to have_css("#calendar")
    within("#opening-hours") do
      expect(page).to have_text("Weekday hours")
      expect(page).to have_css("tr", text: "Monday 09:00 - 17:30")
    end
  end

  it "shows the header typed on the new contact page on the hours page as it was typed" do
    as_actor(:admin) do
      log_in_as(admin, to: new_admin_contact_info_path)
      fill_in "contact_info_email", with: "desk@example.com"
      find("input[type=text][id$='_target_en'], trix-editor[input*='_target_en']").send_keys("Front counter")
      click_button I18n.t("admin_pages.contact_infos.submit_create")
      expect_flash("You've successfully created a new Contact Info !")
    end

    expect(ContactInfo.order(:id).last.opening_hours.map(&:target_en)).to eq(["Front counter"])
    visit hours_path
    within("#opening-hours") { expect(page).to have_css("caption", exact_text: "Front counter") }
  end

  it "keeps the edit of a fourth block when a block is added with the button" do
    %w[Second Third Fourth].each { |name| info.opening_hours.create!(target_en: name, target_fr: name) }

    as_actor(:admin) do
      log_in_as(admin, to: edit_admin_contact_info_path(info))
      fill_in "contact_info_opening_hours_attributes_3_target_en", with: "Fourth, edited"
      find("#addNewOpeningHour", text: "New opening hour").click
      within(all("#openingHours > div:not([hidden])").last) do
        fill_in "English table header", with: "Added"
        footer = find("trix-editor[input*='_notes_en_']")
        footer.click.send_keys("Closed on ")
        first("trix-toolbar button[data-trix-attribute='bold']").click
        footer.send_keys("holidays")
      end
      click_button "Edit Contact Info"
      expect_flash("Contact Info updated")
    end

    expect(info.opening_hours.reload.map(&:target_en))
      .to eq(["Old header", "Second", "Third", "Fourth, edited", "Added"])
    visit hours_path
    within("#opening-hours") do
      expect(page).to have_text("Closed on holidays")
      expect(page).to have_css("strong", exact_text: "holidays")
    end
  end
end
