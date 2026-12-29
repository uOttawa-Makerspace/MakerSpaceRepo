# frozen_string_literal: true

require "rails_helper"

# A day or week of the opening hours that is not "open" turns its time fields off. A field that is
# off is not sent, so the times stored in it are kept.
RSpec.describe "Contact info opening hours states", type: :system do
  let(:admin) { create(:user, :admin) }
  let(:info) { create(:contact_info, name: "Front Desk") }
  let!(:hours) do
    info.opening_hours.create!(target_en: "Weekdays", monday_opening: "09:00", monday_closing: "17:30",
                               friday_opening: "10:00", friday_closed_all_day: "closed")
  end

  before { log_in_as(admin, to: edit_admin_contact_info_path(info)) }

  def field(name, index = 0)
    "contact_info_opening_hours_attributes_#{index}_#{name}"
  end

  def stored_times
    hours.reload.attributes.slice("monday_opening", "monday_closing", "friday_opening")
      .transform_values { it&.strftime("%H:%M") }.values
  end

  def expect_off(*names)
    names.each { expect(page).to have_field(field(it), disabled: true) }
  end

  def expect_on(*names)
    names.each { expect(page).to have_field(field(it), disabled: false) }
  end

  def save
    click_button I18n.t("admin_pages.contact_infos.submit_edit")
    expect_flash("Contact Info updated")
  end

  it "turns a day's times off unless it is open, from the stored state on" do
    expect_off("friday_opening", "friday_closing")
    expect_on("monday_opening", "monday_closing")

    select "closed", from: field("monday_closed_all_day")
    expect_off("monday_opening", "monday_closing")
    select "hidden", from: field("monday_closed_all_day")
    expect_off("monday_opening", "monday_closing")
    select "open", from: field("monday_closed_all_day")
    expect_on("monday_opening", "monday_closing")
  end

  it "keeps the stored times of a day saved as closed" do
    select "closed", from: field("monday_closed_all_day")
    save

    expect(hours.reload.monday_closed_all_day).to eq("closed")
    expect(stored_times).to eq(%w[09:00 17:30 10:00])
  end

  it "keeps the stored days of a week saved as closed, and keeps them off while it is not open" do
    select "closed", from: field("closed_all_week")
    expect_off("monday_opening", "monday_closed_all_day")
    select "open", from: field("closed_all_week")
    expect_on("monday_opening", "monday_closed_all_day")
    expect_off("friday_opening")
    select "hidden", from: field("closed_all_week")
    save

    expect(hours.reload.closed_all_week).to eq("hidden")
    expect(hours.friday_closed_all_day).to eq("closed")
    expect(stored_times).to eq(%w[09:00 17:30 10:00])
  end

  it "keeps a closed week off after its deletion mark is taken back" do
    select "closed", from: field("closed_all_week")
    find("label", text: "Mark for deletion?").click
    expect_off("target_en", "closed_all_week", "monday_opening")
    find("label", text: "Mark for deletion?").click

    expect_on("target_en", "closed_all_week")
    expect_off("monday_opening")
  end

  it "turns off the times of an added block" do
    find("#addNewOpeningHour").click

    within(all("#openingHours > div:not([hidden])").last) do
      find("select[id$='_monday_closed_all_day']").select("closed")
      expect(page).to have_css("input[id$='_monday_opening']:disabled")
    end
    expect_on("monday_opening")
  end
end
