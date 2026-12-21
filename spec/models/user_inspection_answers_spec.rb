# frozen_string_literal: true

require "rails_helper"

# Answers the admin user inspection reads from the models.
RSpec.describe User, "inspection answers" do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, :regular_user) }

  before { travel_to Time.zone.local(2026, 3, 10, 12, 0, 0) }

  describe "#booking_access_state", mutant_expression: "User#booking_access_state" do
    it "is none without access or a request" do
      expect(user.booking_access_state).to eq(:none)
    end

    it "is pending while a request waits for an answer" do
      user.request_booking_access(comments: "I need the room", identity: "GNG")
      expect(user.booking_access_state).to eq(:pending)
    end

    it "is granted once the user may book" do
      user.update_columns(booking_approval: true)
      expect(user.booking_access_state).to eq(:granted)
    end
  end

  describe "#demoted_certifications", mutant_expression: "User#demoted_certifications" do
    it "lists only the user's certifications that were taken away" do
      demoted = create(:certification, :inactive, user: user)
      create(:certification, user: user)
      create(:certification, :inactive)

      expect(user.demoted_certifications).to contain_exactly(demoted)
    end
  end

  describe "#highest_certifications_by_training", mutant_expression: "User#highest_certifications_by_training" do
    it "lists the highest certification of each training by training name" do
      later = create(:certification, user: user)
      earlier = create(:certification, user: user)
      later.training_session.training.update!(name_en: "Welding")
      earlier.training_session.training.update!(name_en: "Laser cutting")

      expect(user.highest_certifications_by_training).to eq([earlier, later])
    end
  end
end

RSpec.describe LabSession, ".last_sign_in_per_space", mutant_expression: "LabSession.last_sign_in_per_space" do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, :regular_user) }

  before { travel_to Time.zone.local(2026, 3, 10, 12, 0, 0) }

  it "gives the latest sign in of each space, by space name, leaving out other users' visits" do
    lab = create(:space, name: "Lab")
    atelier = create(:space, name: "Atelier")
    create(:lab_session, user: user, space: lab, sign_in_time: 3.days.ago, sign_out_time: 3.days.ago + 1.hour)
    create(:lab_session, user: user, space: lab, sign_in_time: 1.day.ago, sign_out_time: 1.day.ago + 1.hour)
    create(:lab_session, user: user, space: atelier, sign_in_time: 5.days.ago, sign_out_time: 5.days.ago + 1.hour)
    create(:lab_session, space: atelier, sign_in_time: 1.hour.ago, sign_out_time: 1.hour.from_now)

    expect(user.lab_sessions.last_sign_in_per_space).to eq([["Atelier", 5.days.ago], ["Lab", 1.day.ago]])
  end
end

RSpec.describe SubSpaceBooking, ".not_ended", mutant_expression: "SubSpaceBooking.not_ended" do
  include ActiveSupport::Testing::TimeHelpers

  before { travel_to Time.zone.local(2026, 3, 10, 12, 0, 0) }

  it "keeps bookings still running or to come, not those that ended or end now" do
    running = create(:sub_space_booking, start_time: 1.hour.ago, end_time: 1.hour.from_now)
    to_come = create(:sub_space_booking, start_time: 1.day.from_now, end_time: 1.day.from_now + 1.hour)
    create(:sub_space_booking, start_time: 2.hours.ago, end_time: 1.hour.ago)
    create(:sub_space_booking, start_time: 1.hour.ago, end_time: Time.current)

    expect(described_class.not_ended).to contain_exactly(running, to_come)
  end
end
