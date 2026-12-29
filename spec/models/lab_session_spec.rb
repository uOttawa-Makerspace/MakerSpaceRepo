require "rails_helper"

RSpec.describe LabSession, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:user).without_validating_presence }
      it { should belong_to(:space).without_validating_presence }
    end
  end

  describe "Scopes" do
    context "#active" do
      it "counts a session as over once its sign out time is reached" do
        freeze_time do
          lab_user = create(:user, :regular_user)
          ending = create(:lab_session, user: lab_user, sign_in_time: 1.hour.ago, sign_out_time: Time.zone.now)
          ahead = create(:lab_session, user: lab_user, sign_in_time: 1.hour.ago, sign_out_time: 1.second.from_now)
          expect(LabSession.active).to contain_exactly(ahead)
          expect(LabSession.active_for_user(lab_user)).to contain_exactly(ahead)
          expect(ending.reload.sign_out).to be_nil
          expect(ending.sign_out_time).to eq(Time.zone.now)
        end
      end
    end

    context "#active_for_user" do
      it "should return only active lab sessions" do
        lab_user = create(:user, :regular_user)
        current_session =
          create(
            :lab_session,
            user: lab_user,
            sign_in_time: DateTime.now - 3.hours,
            # Still signed in to space
            sign_out_time: DateTime.now + -3.hours + 8.hours
          )
        old_session =
          create(
            :lab_session,
            user: lab_user,
            # signed in yesterday
            sign_in_time: DateTime.now - 1.day,
            sign_out_time: DateTime.now - 1.day + 3.hours
          )
        expect(LabSession.active_for_user(lab_user).count).to eq(1)
        LabSession.active_for_user(lab_user).last.sign_out
        current_session.reload
        old_session.reload
        # sign out now in the past
        expect(current_session.sign_out_time).to be <= DateTime.now
        # Make sure we don't affect other records ;-;
        expect(
          current_session.sign_out_time
        ).to_not eq old_session.sign_out_time
      end
    end
  end

  describe "ended and active?" do
    it "tells running, ending-now and over sessions apart" do
      freeze_time do
        other = create(:space)
        base = { user: create(:user, :regular_user), space: create(:space), sign_in_time: 1.hour.ago }
        ahead = create(:lab_session, **base, sign_out_time: 1.second.from_now)
        ending = create(:lab_session, **base, sign_out_time: Time.zone.now)
        over = create(:lab_session, **base, sign_out_time: 1.second.ago)
        expect(LabSession.ended).to contain_exactly(over)
        expect([ahead, ending, over].map(&:active?)).to eq([true, false, false])
        expect(ahead.active_in?(ahead.space)).to be(true)
        expect(ahead.active_in?(other)).to be(false)
        expect(over.active_in?(over.space)).to be(false)
      end
    end
  end

  describe ".sign_in" do
    let(:space) { create(:space) }
    let(:user) { create(:user, :regular_user) }

    it "opens a session of LabSession::LENGTH and says so" do
      freeze_time do
        expect(LabSession.sign_in(user, space)).to be(true)
        row = LabSession.sole
        expect(row).to have_attributes(user_id: user.id, space_id: space.id, sign_in_time: Time.zone.now,
                                       sign_out_time: Time.zone.now + 6.hours, mac_address: nil)
      end
      expect(LabSession::LENGTH).to eq(6.hours)
    end

    it "records the reader's mac address" do
      LabSession.sign_in(user, space, mac_address: "aa:bb")
      expect(LabSession.sole.mac_address).to eq("aa:bb")
    end

    it "keeps the session of a user already in the space" do
      LabSession.sign_in(user, space)
      expect(LabSession.sign_in(user, space)).to be(false)
      expect(LabSession.where(user_id: user.id).count).to eq(1)
    end

    it "signs in again once the earlier session ended, and leaves the first space on signing in to another" do
      create(:lab_session, user: user, space: space, sign_in_time: 3.hours.ago, sign_out_time: 1.hour.ago)
      expect(LabSession.sign_in(user, space)).to be(true)
      second = create(:space)
      expect(LabSession.sign_in(user, second)).to be(true)
      expect(LabSession.active_for_user(user).pluck(:space_id)).to eq([second.id])
    end

    def running(who, where, **attributes)
      create(:lab_session, user: who, space: where, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now,
                           **attributes)
    end

    it "ends the user's running visits everywhere else, and no other visit" do
      freeze_time do
        elsewhere = [running(user, create(:space)), running(user, create(:space)), running(user, nil)]
        over = running(user, create(:space), sign_out_time: 1.minute.ago)
        somebody_else = running(create(:user, :regular_user), create(:space))

        expect(LabSession.sign_in(user, space)).to be(true)

        expect(elsewhere.map { |visit| visit.reload.sign_out_time }).to all(eq(Time.zone.now))
        expect(over.reload.sign_out_time).to eq(1.minute.ago)
        expect(somebody_else.reload).to be_active
        expect(LabSession.active_for_user(user).pluck(:space_id)).to eq([space.id])
      end
    end

    it "keeps the visit of a user already in the space and still ends the ones elsewhere" do
      here = running(user, space)
      elsewhere = running(user, create(:space))

      expect(LabSession.sign_in(user, space)).to be(false)

      expect(elsewhere.reload).not_to be_active
      expect(here.reload).to be_active
      expect(LabSession.where(user: user).count).to eq(2)
    end

    describe "telling the dashboards of the spaces left" do
      include_context "with test cable adapter"

      let(:left) { create(:space) }

      def table_updates(of) = ActionCable.server.pubsub.broadcasts(StaffDashboardChannel.table_stream(of.id, :en)).size

      it "tells each space left once, and no space the user was not leaving" do
        2.times { running(user, left) }
        also_left = create(:space)
        running(user, also_left)
        gone_before = create(:space)
        running(user, gone_before, sign_out_time: 1.minute.ago)
        others_only = create(:space)
        running(create(:user, :regular_user), others_only)

        LabSession.sign_in(user, space)

        expect([left, also_left, space, gone_before, others_only].map { |of| table_updates(of) }).to eq([1, 1, 0, 0, 0])
      end

      it "tells them once an outer transaction commits, and not before" do
        running(user, left)

        LabSession.transaction(requires_new: true) do
          LabSession.sign_in(user, space)
          expect(table_updates(left)).to eq(0)
        end

        expect(table_updates(left)).to eq(1)
      end

      it "reports a dashboard that cannot be redrawn, tells the others and still answers that the user signed in" do
        running(user, left)
        running(user, create(:space))
        told = []
        allow(StaffDashboardChannel).to receive(:send_tap_out).and_wrap_original do |original, who, space_id|
          told << space_id
          raise "no dashboard" if told.one?

          original.call(who, space_id)
        end
        allow(HandledError).to receive(:report)

        expect(LabSession.sign_in(user, space)).to be(true)

        expect(told.size).to eq(2)
        expect(ActionCable.server.pubsub.broadcasts(StaffDashboardChannel.table_stream(told.last, :en)).size).to eq(1)
        expect(HandledError).to have_received(:report)
          .with(kind_of(RuntimeError), source: "lab_session.announce_departures", space_id: told.first).once
      end

      it "tells nobody when the sign in is rolled back" do
        visit = running(user, left)

        LabSession.transaction(requires_new: true) do
          LabSession.sign_in(user, space)
          raise ActiveRecord::Rollback
        end

        expect(table_updates(left)).to eq(0)
        expect(visit.reload).to be_active
      end
    end
  end

  describe ".sign_in_all" do
    include_context "with test cable adapter"

    let(:space) { create(:space) }
    let(:left) { create(:space) }
    let(:users) { create_list(:user, 3, :regular_user) }

    def table_updates(of) = ActionCable.server.pubsub.broadcasts(StaffDashboardChannel.table_stream(of.id, :en)).size

    before do
      users.each do |user|
        create(:lab_session, user: user, space: left, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      end
    end

    it "signs everyone in and tells a space once however many left it" do
      allow(StaffDashboardChannel).to receive(:send_tap_out).and_call_original

      LabSession.sign_in_all(users, space)

      expect(LabSession.active.pluck(:user_id, :space_id)).to match_array(users.map { |user| [user.id, space.id] })
      expect(StaffDashboardChannel).to have_received(:send_tap_out).with(users.last, left.id).once
      expect(table_updates(left)).to eq(1)
    end

    it "still tells the spaces left by those signed in before a sign in failed" do
      allow(LabSession).to receive(:create!).and_call_original
      allow(LabSession).to receive(:create!).with(hash_including(user_id: users.second.id))
                                            .and_raise(ActiveRecord::RecordInvalid)

      expect { LabSession.sign_in_all(users, space) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(LabSession.active.where(space: left).pluck(:user_id)).to contain_exactly(users.second.id, users.third.id)
      expect(table_updates(left)).to eq(1)
    end

    it "raises the error of the failed sign in, not that of a dashboard that cannot be redrawn" do
      allow(LabSession).to receive(:create!).and_call_original
      allow(LabSession).to receive(:create!).with(hash_including(user_id: users.second.id))
                                            .and_raise(ActiveRecord::RecordInvalid)
      allow(StaffDashboardChannel).to receive(:send_tap_out).and_raise("no dashboard")

      expect { LabSession.sign_in_all(users, space) }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe ".sign_out" do
    let(:space) { create(:space) }
    let(:other_space) { create(:space) }
    let(:user) { create(:user, :regular_user) }

    it "ends every active session in the space and leaves other spaces and ended sessions alone" do
      freeze_time do
        a = create(:lab_session, user: user, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
        b = create(:lab_session, user: user, space: space, sign_in_time: 1.hour.ago, sign_out_time: 3.hours.from_now)
        elsewhere = create(:lab_session, user: user, space: other_space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
        ended_at = 1.hour.ago
        ended = create(:lab_session, user: user, space: space, sign_in_time: 3.hours.ago, sign_out_time: ended_at)

        expect(LabSession.sign_out(user, space)).to eq(2)
        expect([a, b].map { |row| row.reload.sign_out_time }).to all(eq(Time.zone.now))
        expect(elsewhere.reload.sign_out_time).to be > Time.zone.now
        expect(ended.reload.sign_out_time).to eq(ended_at)
      end
    end

    it "does nothing for a user who is not in the space" do
      expect(LabSession.sign_out(user, space)).to eq(0)
    end
  end

  describe ".sign_out_all" do
    it "ends every active session in the space, for every user, and no other space" do
      space = create(:space)
      mine = create_list(:lab_session, 2, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      elsewhere = create(:lab_session, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      expect(LabSession.sign_out_all(space)).to eq(2)
      expect(mine.map { |row| row.reload.sign_out_time }).to all(be <= Time.zone.now)
      expect(elsewhere.reload.sign_out_time).to be > Time.zone.now
    end
  end

  describe ".count_by_shown_faculty" do
    it "counts each visit under the visitor's shown faculty, a deleted visitor's too, and a visit with no user as unknown" do
      space = create(:space)
      verified = create(:user, :regular_user, faculty: "Arts")
      UoengProfile.create!(user: verified, faculty_code: "GENIE", faculty: "Engineering", source: "email", checked_at: Time.current)
      gone = create(:user, :regular_user, faculty: "Science")
      [verified, verified, gone].each { |user| create(:lab_session, space: space, user: user) }
      gone.soft_delete!
      create(:lab_session, space: space, user: gone).update_columns(user_id: nil)
      expect(LabSession.count_by_shown_faculty).to eq("Engineering" => 2, "Science" => 1, "unknown" => 1)
    end

    it "lists the faculties in alphabetical order, unknown among them and a missing faculty last" do
      space = create(:space)
      %w[Telfer Science Medicine Arts].each do |faculty|
        user = create(:user, :regular_user)
        user.update_columns(faculty: faculty)
        create(:lab_session, space: space, user: user)
      end
      create(:lab_session, space: space, user: create(:user, :regular_user).tap { |user| user.update_columns(faculty: nil) })
      create(:lab_session, space: space).update_columns(user_id: nil)
      expect(LabSession.count_by_shown_faculty.keys).to eq(["Arts", "Medicine", "Science", "Telfer", "unknown", nil])
    end
  end
end
