# frozen_string_literal: true

require "rails_helper"

# Editing a booking (SubSpaceBookingController#update) mails the booker an "updated" confirmation once the change is
# saved, and only when the time, room, title or description changed. A refused or invalid edit, or one that changes
# nothing, sends no mail. Only the owner (while the booking is not approved) or an admin may edit.
RSpec.describe "Sub space booking update mail",
  :booking_clock,
  type: :request,
  mutant_expression: "SubSpaceBookingController#update" do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    ActionMailer::Base.deliveries.clear
  end

  let(:space) { create(:space) }
  let(:room) { create(:sub_space, space: space, name: "Laser Room") }
  let(:other_room) { create(:sub_space, space: space, name: "Print Room") }
  let(:owner) do
    create(:user, :regular_user, booking_approval: true, name: "Pat Booker", email: "pat.booker@example.com")
  end
  let(:booking) do
    create(:sub_space_booking, sub_space: room, user: owner, name: "Robot Club", description: "Weekly build",
                               start_time: Time.zone.parse("2027-04-03 10:00"),
                               end_time: Time.zone.parse("2027-04-03 11:00")).tap do |b|
      b.change_status!(@pending_status)
    end
  end

  def log_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  def sign_in_as(role)
    return if role == :guest

    log_in!(create(:user, { regular: :regular_user, staff: :staff, admin: :admin }.fetch(role), booking_approval: true))
  end

  def update_booking(target = booking, format: :html, **attrs)
    patch sub_space_booking_update_path(sub_space_booking_id: target.id, format: format),
          params: { sub_space_booking: attrs }
  end

  def delivered
    ActionMailer::Base.deliveries
  end

  def text_of(mail)
    Nokogiri::HTML(mail.body.decoded).text.squish
  end

  let(:unchanged) do
    { start_time: "2027-04-03 10:00", end_time: "2027-04-03 11:00", name: "Robot Club", description: "Weekly build" }
  end

  describe "a change the booker cares about" do
    it "mails the owner who moved their own booking, with the new times" do
      log_in!(owner)
      perform_enqueued_jobs do
        update_booking(**unchanged, start_time: "2027-04-03 12:00", end_time: "2027-04-03 13:30")
      end

      expect(flash[:notice]).to eq("Successfully updated booking")
      mail = delivered.sole
      expect(mail.to).to eq(["pat.booker@example.com"])
      expect(mail.subject).to eq("Booking updated")
      body = text_of(mail)
      expect(body).to include("Hello Pat Booker,")
      expect(body).to include(
        "Your booking in Laser Room for Weekly build on April 03, 2027 12:00 to April 03, 2027 13:30 has been updated."
      )
      expect(body).to include("You have received this email because your booking was changed.")
      expect(body).not_to include("approved")
    end

    it "mails the booker, not the admin, when an admin moves another user's booking to another room" do
      sign_in_as(:admin)
      perform_enqueued_jobs { update_booking(**unchanged, sub_space_id: other_room.id) }

      expect(booking.reload.sub_space).to eq(other_room)
      mail = delivered.sole
      expect(mail.to).to eq(["pat.booker@example.com"])
      expect(text_of(mail)).to include("Your booking in Print Room for Weekly build")
    end

    it "mails the booker when an admin edits an approved booking's description" do
      booking.change_status!(@approved_status)
      sign_in_as(:admin)
      perform_enqueued_jobs { update_booking(**unchanged, description: "Monthly build") }

      expect(text_of(delivered.sole)).to include("for Monthly build on April 03, 2027 10:00")
    end

    it "mails the booker when a description is added to a booking that had none" do
      booking.update_column(:description, nil) # rubocop:disable Rails/SkipsModelValidations -- a row the form could not make
      log_in!(owner)
      perform_enqueued_jobs { update_booking(**unchanged, description: "Weekly build") }

      expect(text_of(delivered.sole)).to include("Your booking in Laser Room for Weekly build")
    end

    it "mails the booker when only the title changes" do
      log_in!(owner)
      perform_enqueued_jobs { update_booking(**unchanged, name: "Robot Club B") }

      expect(booking.reload.name).to eq("Robot Club B")
      expect(delivered.sole.to).to eq(["pat.booker@example.com"])
    end

    it "mails the booker after a change made from the calendar (JSON)" do
      log_in!(owner)
      perform_enqueued_jobs { update_booking(format: :json, **unchanged, end_time: "2027-04-03 11:30") }

      expect(response).to have_http_status(:ok)
      expect(delivered.sole.subject).to eq("Booking updated")
    end

    it "is written in French for a booker who saved French" do
      owner.update!(locale: "fr")
      log_in!(owner)
      perform_enqueued_jobs do
        update_booking(**unchanged, start_time: "2027-04-03 12:00", end_time: "2027-04-03 13:30")
      end

      mail = delivered.sole
      expect(mail.subject).to eq("Réservation modifiée")
      body = text_of(mail)
      expect(body).to include("Bonjour Pat Booker,")
      expect(body).to include(
        "Votre réservation dans Laser Room pour Weekly build du 03 avril 2027 à 12:00 au 03 avril 2027 à 13:30 " \
        "a été modifiée."
      )
      expect(body).to include("Vous avez reçu ce courriel parce que votre réservation a été modifiée.")
    end
  end

  describe "no mail" do
    it "when the owner saves the booking without changing anything" do
      log_in!(owner)
      perform_enqueued_jobs { update_booking(**unchanged) }

      expect(flash[:notice]).to eq("Successfully updated booking")
      expect(delivered).to be_empty
    end

    it "when the times are sent blank (they stay as stored) and nothing else changes" do
      log_in!(owner)
      perform_enqueued_jobs { update_booking(**unchanged, start_time: "", end_time: "") }

      expect(delivered).to be_empty
    end

    it "when only the seconds of a stored time differ from the minute the form sends" do
      booking.update!(start_time: Time.zone.parse("2027-04-03 10:00:30"))
      log_in!(owner)
      perform_enqueued_jobs { update_booking(**unchanged) }

      expect(delivered).to be_empty
    end

    it "when an admin changes only whether the booking blocks the room" do
      sign_in_as(:admin)
      perform_enqueued_jobs { update_booking(**unchanged, blocking: "1") }

      expect(booking.reload.blocking).to be(true)
      expect(delivered).to be_empty
    end

    it "when a booking with no stored description is saved with an empty one (refused as invalid)" do
      booking.update_column(:description, nil) # rubocop:disable Rails/SkipsModelValidations -- a row the form could not make
      log_in!(owner)
      perform_enqueued_jobs { update_booking(**unchanged, description: "") }

      expect(response).to have_http_status(:ok)
      expect(booking.reload.description).to be_nil
      expect(delivered).to be_empty
    end

    it "when an admin moves their own room block" do
      admin = create(:user, :admin, booking_approval: true, email: "room.admin@example.com")
      block = create(:sub_space_booking, sub_space: room, user: admin, blocking: true, name: "Closed",
                                         description: "Maintenance",
                                         start_time: Time.zone.parse("2027-04-04 10:00"),
                                         end_time: Time.zone.parse("2027-04-04 12:00"))
      log_in!(admin)
      perform_enqueued_jobs do
        update_booking(block, start_time: "2027-04-04 13:00", end_time: "2027-04-04 15:00", description: "Repairs")
      end

      expect(block.reload.description).to eq("Repairs")
      expect(delivered).to be_empty
    end

    it "when an admin turns another user's booking into a block while moving it" do
      sign_in_as(:admin)
      perform_enqueued_jobs { update_booking(**unchanged, blocking: "1", name: "Closed") }

      expect(booking.reload.blocking).to be(true)
      expect(delivered).to be_empty
    end

    it "when the edit is invalid and nothing is saved" do
      log_in!(owner)
      perform_enqueued_jobs do
        update_booking(**unchanged, start_time: "2027-04-03 12:00", end_time: "2027-04-03 11:00")
      end

      expect(booking.reload.start_time).to eq(Time.zone.parse("2027-04-03 10:00"))
      expect(delivered).to be_empty
    end

    it "when the new times overlap an admin block and the edit is refused" do
      create(:sub_space_booking, sub_space: room, user: create(:user, :admin), blocking: true,
                                 start_time: Time.zone.parse("2027-04-03 12:00"),
                                 end_time: Time.zone.parse("2027-04-03 14:00"))
      log_in!(owner)
      perform_enqueued_jobs do
        update_booking(**unchanged, start_time: "2027-04-03 12:30", end_time: "2027-04-03 13:30")
      end

      expect(booking.reload.start_time).to eq(Time.zone.parse("2027-04-03 10:00"))
      expect(delivered).to be_empty
    end

    it "when the owner tries to edit their approved booking and is refused" do
      booking.change_status!(@approved_status)
      log_in!(owner)
      perform_enqueued_jobs { update_booking(**unchanged, name: "Changed") }

      expect(flash[:alert]).to eq("You do not have permission to edit this booking")
      expect(booking.reload.name).to eq("Robot Club")
      expect(delivered).to be_empty
    end

    %i[guest regular staff].each do |role|
      it "when a #{role} who does not own the booking is refused" do
        booking
        sign_in_as(role)
        perform_enqueued_jobs { update_booking(**unchanged, name: "Changed") }

        expect(response).to redirect_to(role == :guest ? login_path : root_path)
        expect(booking.reload.name).to eq("Robot Club")
        expect(delivered).to be_empty
      end
    end
  end
end
