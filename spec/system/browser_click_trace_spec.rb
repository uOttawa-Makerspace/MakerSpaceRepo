# frozen_string_literal: true

require "rails_helper"

# The failure report of a browser example lists the presses, clicks and form
# refusals the browser saw (spec/support/click_trace.rb), so a click that changed
# nothing can be explained from the CI artifact alone.
RSpec.describe "Test browser click trace", type: :system do
  let(:member) { create(:user, :regular_user, booking_approval: false) }

  before { log_in_as(member, to: sub_space_booking_index_path) }

  def trace_lines
    report = SystemDiagnostics.report(page, "default")
    report[/== presses and clicks.*?\n\n/m].lines.drop(1).map(&:strip).reject(&:empty?)
  end

  it "records each click with the element hit, its state after the click and the forms the browser refused" do
    choose "identity_staff"
    fill_in "comments", with: "Capstone laser cutting"
    click_button "Submit Request"
    expect(page).to have_css("#supervisor_error", text: "Please choose a staff member as your supervisor.")
    choose "identity_other"
    expect(page).to have_checked_field("identity_other")

    lines = trace_lines
    staff = 'input#identity_staff\[name=identity\]\[type=radio\]'
    expect(lines).to include(a_string_matching(
      /\bclick\s+#{staff}\s+at \(\d+,\d+\) hit input#identity_staff.* prevented=false checked=true/
    ))
    expect(lines).to include(a_string_matching(/\binvalid\s+select#supervisor\[name=supervisor\].* prevented=false/))
    expect(lines).to include(a_string_matching(
      /\bclick\s+input#identity_other\[name=identity\]\[type=radio\]\s+at .* prevented=false checked=true .*sub_space/
    ))
    expect(lines.join("\n")).not_to include("Capstone")
  end

  it "leaves out the events recorded before the example began" do
    choose "identity_gng"
    expect(trace_lines).to include(a_string_matching(/\bclick\s+input#identity_gng/))

    SystemDiagnostics.reset! # what runs before the next example
    expect(trace_lines).to eq(["(none recorded)"])
  end

  it "says the trace could not be read on a page without storage" do
    choose "identity_gng"
    visit "about:blank" # no origin, so Chrome refuses sessionStorage

    expect(trace_lines).to match([/\A\(unavailable \(Selenium::WebDriver::Error::\w+\)\)\z/])
  end
end
