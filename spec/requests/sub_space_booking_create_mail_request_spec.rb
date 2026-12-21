# frozen_string_literal: true

require "rails_helper"

# The mail sent when a booking is created (SubSpaceBookingController#create): a normal booking mails the managers
# and/or the booker by its status; a room block (an admin closing the room) mails nobody.
RSpec.describe "Sub space booking create mail",
  :booking_clock,
  type: :request,
  mutant_expression: "SubSpaceBookingController#create" do
  before do
    create(:booking_status, :pending)
    create(:booking_status, :approved)
    ActionMailer::Base.deliveries.clear
  end

  let(:manager) { create(:user, :admin, email: "room.manager@example.com") }
  let(:space) { create(:space).tap { |s| s.space_managers << manager } }
  let(:room) { create(:sub_space, space: space, name: "Laser Room", approval_required: true) }
  let(:admin) { create(:user, :admin, booking_approval: true, email: "booking.admin@example.com") }

  def log_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  def create_booking(**extra)
    post sub_space_booking_index_path, as: :json,
                                       params: { sub_space_booking: {
                                         sub_space_id: room.id, start_time: "2027-04-03 10:00",
                                         end_time: "2027-04-03 11:00", name: "N", description: "D"
                                       }.merge(extra) }
  end

  def delivered
    ActionMailer::Base.deliveries
  end

  it "mails the managers when a user's booking waits for approval" do
    log_in!(create(:user, :regular_user, booking_approval: true))
    perform_enqueued_jobs { create_booking }

    expect(response).to have_http_status(:no_content)
    expect(delivered.map(&:to)).to eq([["room.manager@example.com"]])
    expect(delivered.sole.subject).to eq("Booking needs approval")
  end

  it "mails an admin the approved booking they made" do
    log_in!(admin)
    perform_enqueued_jobs { create_booking }

    expect(response).to have_http_status(:no_content)
    expect(delivered.map(&:to)).to eq([["booking.admin@example.com"]])
    expect(delivered.sole.subject).to eq("Booking approved")
  end

  it "mails nobody when an admin blocks the room" do
    log_in!(admin)
    perform_enqueued_jobs { create_booking(blocking: true) }

    expect(response).to have_http_status(:no_content)
    expect(SubSpaceBooking.where(sub_space: room, blocking: true).count).to eq(1)
    expect(delivered).to be_empty
  end

  it "mails nobody when an admin blocks the room every week" do
    log_in!(admin)
    perform_enqueued_jobs do
      create_booking(blocking: true, recurring: true, recurring_frequency: "weekly", recurring_end: "2027-04-17")
    end

    expect(response).to have_http_status(:no_content)
    expect(SubSpaceBooking.where(sub_space: room, blocking: true).count).to eq(3)
    expect(delivered).to be_empty
  end
end
