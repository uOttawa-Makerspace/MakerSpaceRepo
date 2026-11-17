# frozen_string_literal: true

require "rails_helper"

# A calendar page left by a Turbo visit with its dialog open comes back, from
# Turbo's copy of the page, with the dialog closed and its form empty, and no
# backdrop left over the page.
RSpec.describe "Calendar dialogs on a page restored from the Turbo cache", type: :system do
  include ActiveSupport::Testing::TimeHelpers

  let!(:space) { create(:space, name: "Calendar Lab") }

  around { |ex| travel_to(Time.zone.local(2027, 3, 16, 12)) { ex.run } }

  def expect_closed_and_unlocked(dialog)
    expect(page).to have_no_css("#{dialog}.show", visible: :all)
    expect(page).to have_no_css(".modal-backdrop", visible: :all)
    expect(page).to have_no_css("body.modal-open", visible: :all)
  end

  # The title sits in a folded section of the dialog: typed in by script.
  def type_title
    page.execute_script("document.getElementById('title').value = 'Left open'")
    expect(find_by_id("title", visible: :all).value).to eq("Left open")
  end

  it "empties the admin event dialog and drops its ready marks" do
    admin = create(:user, :admin, space_id: space.id)
    create(:staff_space, user: admin, space: space)
    log_in_as(admin, to: admin_calendar_index_path, local_storage: { fullCalendarDefaultDateAdmin: CalendarJsHelpers::WEEK_MIDDAY })
    wait_for_admin_calendar_scripts
    click_button "+ Add Event"
    expect(page).to have_css("#eventModal[data-shown='true']")
    type_title

    leave_and_restore(admin_calendar_index_path)

    expect_closed_and_unlocked("#eventModal")
    expect(page).to have_no_css("#eventModal[data-shown]", visible: :all)
    expect(page).to have_no_css("#eventModal .ts-wrapper", visible: :all)
    expect(find_by_id("title", visible: :all).value).to eq("")
  end

  it "empties the staff unavailability dialog" do
    staff = create(:user, :staff, space_id: space.id)
    create(:staff_space, user: staff, space: space)
    log_in_as(staff, to: staff_unavailabilities_path, local_storage: { fullCalendarDefaultDateStaffUnavailabilities: CalendarJsHelpers::WEEK_MIDDAY })
    expect(page).to have_css("#calendar .fc-toolbar-title", text: "Mar 14 – 20, 2027")
    click_button "+ Add Unavailability"
    expect(page).to have_css("#unavailabilityModal.show")
    type_title

    leave_and_restore(staff_unavailabilities_path)

    expect_closed_and_unlocked("#unavailabilityModal")
    expect(find_by_id("title", visible: :all).value).to eq("")
  end
end
