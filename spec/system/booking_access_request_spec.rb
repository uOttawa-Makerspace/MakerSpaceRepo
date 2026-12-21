# frozen_string_literal: true

require "rails_helper"

# A member without booking access asks for it on the MakerRoom page. A refused request shows the form
# again with what the member chose and typed, and the message beside the field to fix.
RSpec.describe "Booking access request", type: :system do
  let(:member) { create(:user, :regular_user, booking_approval: false) }

  before { log_in_as(member, to: sub_space_booking_index_path) }

  def submit_request
    click_button "Submit Request"
  end

  it "refuses a reason of only spaces in the browser, then sends the request once the reason is written" do
    choose "identity_gng"
    fill_in "comments", with: "   "
    submit_request

    expect(page).to have_css("#comments_error", text: "Please provide a reason for booking access.")
    expect(page).to have_current_path(sub_space_booking_index_path)
    expect(UserBookingApproval.where(user: member)).to be_empty

    fill_in "comments", with: "Capstone laser cutting"
    expect(page).to have_no_css("#comments_error")
    submit_request

    expect(page).to have_content("Access request submitted successfully.")
    expect(UserBookingApproval.where(user: member).pluck(:identity, :comments))
      .to eq([["GNG", "Capstone laser cutting"]])
  end

  it "refuses a Staff request until a supervisor is chosen, then sends it to that supervisor" do
    SpaceManagerJoin.create!(user: create(:user, :admin, name: "Ada Admin"), space: create(:space))
    visit sub_space_booking_index_path
    choose "identity_staff"
    expect(page).to have_select("supervisor", selected: "Choose a supervisor")
    fill_in "comments", with: "Capstone laser cutting"
    submit_request

    expect(page).to have_css("#supervisor_error", text: "Please choose a staff member as your supervisor.")
    expect(page).to have_current_path(sub_space_booking_index_path)
    expect(UserBookingApproval.where(user: member)).to be_empty

    select "Ada Admin", from: "supervisor"
    expect(page).to have_no_css("#supervisor_error")
    submit_request

    expect(page).to have_content("Access request submitted successfully.")
    expect(UserBookingApproval.where(user: member).pluck(:identity, :comments))
      .to eq([["Staff", "Capstone laser cutting"]])
  end

  it "refuses a Staff request when no supervisor can be chosen, and sends it once another identity is picked" do
    choose "identity_staff"
    fill_in "comments", with: "Capstone laser cutting"
    submit_request

    expect(page).to have_css("#supervisor_error", text: "Please choose a staff member as your supervisor.")
    expect(page).to have_checked_field("identity_staff")
    expect(page).to have_field("comments", with: "Capstone laser cutting")
    expect(UserBookingApproval.where(user: member)).to be_empty

    choose "identity_other"
    submit_request

    expect(page).to have_content("Access request submitted successfully.")
    expect(UserBookingApproval.where(user: member).pluck(:identity, :comments))
      .to eq([["Other", "Capstone laser cutting"]])
  end
end
