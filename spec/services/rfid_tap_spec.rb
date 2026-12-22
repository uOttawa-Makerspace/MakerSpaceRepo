# frozen_string_literal: true

require "rails_helper"

# The toggle of RfidTap#call: sign in, sign out, switch space, and the repeat window that
# ignores a second tap of the same card in the same space soon after the session started.
RSpec.describe RfidTap do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  include_context "with test cable adapter"

  let(:space) { create(:space) }
  let(:other_space) { create(:space) }
  let(:owner) { create(:user, :regular_user) }
  let!(:rfid) { create(:rfid, user: owner) }

  def tap_in(space: self.space)
    described_class.call(card: rfid.card_number, space: space, mac_address: nil)
  end

  # Strictly in the future: under frozen time a session signed out at this very instant still counts as active.
  def active_sessions = LabSession.where(user: owner).where("sign_out_time > ?", Time.current)

  it "uses a 60 second repeat window" do
    expect(described_class::REPEAT_WINDOW).to eq(60.seconds)
  end

  it "signs in a user with no active session and queues the membership check" do
    expect { expect(tap_in.outcome).to eq(:sign_in) }.to have_enqueued_job(CardTapJob).with(rfid, space.id)
    expect(active_sessions.pluck(:space_id)).to eq([space.id])
  end

  it "names the card owner on a sign in, a repeat tap and a sign out, and no one for an unlinked card" do
    freeze_time do
      expect(tap_in.user).to eq(owner)
      expect(tap_in.user).to eq(owner)
      travel(described_class::REPEAT_WINDOW + 1.second)
      expect(tap_in).to have_attributes(outcome: :sign_out, user: owner)
    end
    unlinked = create(:rfid, user: nil)
    expect(described_class.call(card: unlinked.card_number, space: space, mac_address: nil))
      .to have_attributes(outcome: :unlinked_card, user: nil)
  end

  describe "a second tap of the same card in the same space" do
    it "is answered as signed in, within the window of the session start, and changes nothing" do
      freeze_time do
        tap_in
        travel(described_class::REPEAT_WINDOW - 1.second)
        session = active_sessions.sole
        sign_outs = TapBoxLog.where(event_type: TapBoxLog::SIGN_OUT)
        expect { expect(tap_in.outcome).to eq(:sign_in) }.not_to have_enqueued_job(CardTapJob)
        expect(LabSession.where(user: owner).count).to eq(1)
        expect(sign_outs.count).to eq(0)
        expect(session.reload.sign_out_time).to be > Time.current
        expect(active_sessions.sole).to eq(session)
      end
    end

    it "does not broadcast a table update or a modal" do
      freeze_time do
        tap_in
        expect { tap_in }.not_to have_broadcasted_to(StaffDashboardChannel.table_stream(space.id, :en)).from_channel(Turbo::StreamsChannel)
        expect { tap_in }.not_to have_broadcasted_to("space_event_#{space.id}")
      end
    end

    it "measures the window from the session start, not from the last tap" do
      freeze_time do
        tap_in
        travel(40.seconds)
        expect(tap_in.outcome).to eq(:sign_in)
        travel(30.seconds)
        # 70 seconds after the session started, though only 30 after the repeat tap
        expect(tap_in.outcome).to eq(:sign_out)
        expect(active_sessions).to be_empty
      end
    end

    it "signs out once the window has passed" do
      freeze_time do
        tap_in
        travel(described_class::REPEAT_WINDOW + 1.second)
        expect(tap_in.outcome).to eq(:sign_out)
        expect(active_sessions).to be_empty
      end
    end

    it "signs out at exactly the window length" do
      freeze_time do
        tap_in
        travel(described_class::REPEAT_WINDOW)
        expect(tap_in.outcome).to eq(:sign_out)
      end
    end

    it "starts a new window with the next sign in" do
      freeze_time do
        tap_in
        travel(described_class::REPEAT_WINDOW + 1.second)
        expect(tap_in.outcome).to eq(:sign_out)
        expect(tap_in.outcome).to eq(:sign_in)
        session = active_sessions.sole
        expect(session.sign_in_time).to eq(Time.current)
        expect(tap_in.outcome).to eq(:sign_in)
        expect(active_sessions.sole).to eq(session)
      end
    end
  end

  describe "a tap in a different space within the window" do
    it "is a space switch: signs out of the first space and in to the second" do
      freeze_time do
        tap_in
        travel(10.seconds)
        expect(tap_in(space: other_space).outcome).to eq(:sign_in)
        expect(active_sessions.pluck(:space_id)).to eq([other_space.id])
        expect(TapBoxLog.where(event_type: TapBoxLog::SIGN_OUT).last.details).to include("action" => "space_switch")
      end
    end

    it "then ignores a repeat in the second space, and signs out after the window" do
      freeze_time do
        tap_in
        travel(10.seconds)
        tap_in(space: other_space)
        travel(10.seconds)
        expect(tap_in(space: other_space).outcome).to eq(:sign_in)
        expect(active_sessions.count).to eq(1)
        travel(described_class::REPEAT_WINDOW)
        expect(tap_in(space: other_space).outcome).to eq(:sign_out)
      end
    end
  end

  it "signs out of every space when switching from a user signed in to two spaces" do
    create(:lab_session, user: owner, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    create(:lab_session, user: owner, space: other_space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    third = create(:space)
    expect(tap_in(space: third).outcome).to eq(:sign_in)
    expect(active_sessions.pluck(:space_id)).to eq([third.id])
  end

  it "signs out a session opened by staff over an hour ago when the card is tapped" do
    create(:lab_session, user: owner, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    expect(tap_in.outcome).to eq(:sign_out)
  end

  describe "what a tap from a reader stores" do
    let(:mac) { "aa:bb:cc:dd:ee:ff" }

    around { |example| freeze_time { example.run } }

    def reader_tap(card: rfid.card_number, **options)
      described_class.call(card: card, space: space, mac_address: mac, **options)
    end

    def logged
      TapBoxLog.order(:id).map do |row|
        row.attributes.values_at("event_type", "message", "card_number", "user_id", "space_id", "mac_address")
      end
    end

    def owner_row(event_type, message, at: space)
      [event_type, message, rfid.card_number, owner.id, at.id, mac]
    end

    def recognized_row = owner_row("info", "Card recognized → #{owner.name} (ID: #{owner.id})")

    def sign_in_rows
      [owner_row("sign_in", "#{owner.name} signed into #{space.name}"),
       owner_row("info", "Queuing membership eligibility check for #{owner.name}")]
    end

    it "keeps only an error row, with the reason, for a blank card number" do
      expect { expect(reader_tap(card: "  ").outcome).to eq(:invalid_card) }
        .not_to(change { [Rfid.count, LabSession.count] })
      expect(logged).to eq([["error", "Failed to create RFID record — validation error", "  ", nil, nil, mac]])
      expect(TapBoxLog.sole.details).to include("reason" => "invalid_rfid",
                                                "errors" => [a_string_including("Card number is required.")])
    end

    it "stores an unknown card with the reader that saw it, and a warning row" do
      expect(reader_tap(card: "NEVER-SEEN").outcome).to eq(:new_card)
      expect(Rfid.find_by!(card_number: "NEVER-SEEN")).to have_attributes(user_id: nil, mac_address: mac)
      message = "Brand new unknown card — temporary RFID created, needs linking"
      expect(logged).to eq([["warning", message, "NEVER-SEEN", nil, space.id, mac]])
      expect(TapBoxLog.sole.details).to include("reason" => "new_unknown_card")
      expect(LabSession.count).to eq(0)
    end

    it "moves a known card with no owner to this reader and to now, with a warning row" do
      loose = create(:rfid, user: nil, mac_address: "11:11:11:11:11:11", updated_at: 1.day.ago)
      untouched = create(:rfid, user: nil, mac_address: "22:22:22:22:22:22", updated_at: 1.day.ago)
      expect(reader_tap(card: loose.card_number).outcome).to eq(:unlinked_card)
      expect(loose.reload).to have_attributes(user_id: nil, mac_address: mac, updated_at: Time.current)
      expect(untouched.reload).to have_attributes(mac_address: "22:22:22:22:22:22", updated_at: 1.day.ago)
      expect(logged).to eq([["warning", "Card exists but is NOT linked to any user — box will not flash green",
                             loose.card_number, nil, space.id, mac]])
      expect(TapBoxLog.sole.details).to include("reason" => "unlinked_card")
    end

    it "treats a card linked just after it was read as unowned as the new owner's tap" do
      loose = create(:rfid, user: nil, mac_address: "11:11:11:11:11:11")
      allow(Rfid).to receive(:find_or_create_card).and_wrap_original do |original, *args, **options|
        original.call(*args, **options).tap { Rfid.where(id: loose.id).update_all(user_id: owner.id) }
      end
      expect(reader_tap(card: loose.card_number)).to have_attributes(outcome: :sign_in, user: owner)
      expect(loose.reload.mac_address).to eq("11:11:11:11:11:11")
      expect(active_sessions.pluck(:space_id)).to eq([space.id])
    end

    it "records a sign in on the session and in three rows, timing the card lookup to 0.1 ms" do
      reader_tap(tap_start: 0.25046.seconds.ago)
      expect(active_sessions.sole.mac_address).to eq(mac)
      expect(logged).to eq([recognized_row, *sign_in_rows])
      expect(TapBoxLog.order(:id).first.details)
        .to eq("user_email" => owner.email, "user_username" => owner.username, "resolve_time_ms" => 250.5)
    end

    it "records a sign out and refreshes that space's signed-in table" do
      reader_tap
      travel(described_class::REPEAT_WINDOW + 1.second)
      TapBoxLog.delete_all
      expect { reader_tap }
        .to have_broadcasted_to(StaffDashboardChannel.table_stream(space.id, :en)).from_channel(Turbo::StreamsChannel)
      expect(logged).to eq([recognized_row, owner_row("sign_out", "#{owner.name} signed out of #{space.name}")])
    end

    # Two spaces are left, and only the newest of them gets a sign-out row: what the code does today.
    it "records a space switch and refreshes the table of each space left, once, not of the one entered" do
      first_left = create(:space, name: "First left")
      last_left = create(:space, name: "Last left")
      [first_left, space, first_left, last_left].each do |signed_into|
        create(:lab_session, user: owner, space: signed_into, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      end
      table_updates = lambda do |of|
        ActionCable.server.pubsub.broadcasts(StaffDashboardChannel.table_stream(of.id, :en)).size
      end

      expect { reader_tap }
        .to change { table_updates.call(first_left) }.by(1)
        .and change { table_updates.call(last_left) }.by(1)
        .and change { table_updates.call(space) }.by(0)

      switch = owner_row("sign_out", "#{owner.name} signed out of Last left (switching spaces)")
      expect(logged).to eq([recognized_row, switch, *sign_in_rows])
      expect(TapBoxLog.where(event_type: TapBoxLog::SIGN_OUT).sole.details)
        .to eq("previous_space_id" => last_left.id, "action" => "space_switch")
    end
  end
end
