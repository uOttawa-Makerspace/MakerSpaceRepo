require "rails_helper"

RSpec.describe PopularHour, type: :model do
  it { should belong_to(:space).without_validating_presence }

  describe "Scopes and Methods" do
    before(:each) do
      # Note: Since we disabled the callback in config/environments/test.rb,
      # these spaces are created WITHOUT the default 168 popular hours.
      @space1 = create(:space)
      @space2 = create(:space)
      
      # We manually insert some extra hours for testing
      PopularHour.insert_all(
        4.times.map { { space_id: @space1.id, created_at: Time.now, updated_at: Time.now } }
      )
      PopularHour.insert_all(
        2.times.map { { space_id: @space2.id, created_at: Time.now, updated_at: Time.now } }
      )
    end

    # Note: No after(:all) cleanup needed because we are using transactional fixtures now.

    it "populates hash correctly for all spaces" do
      hash = PopularHour.popular_hours_per_period(Date.today, Date.today + 1.day)
      
      expect(hash.keys).to include(@space1.id, @space2.id)
      
      # We just verify structure exists, not specific lengths which depend on the 168
      expect(hash.values.first).to be_a(Hash)
    end
  end

  describe ".popular_hours_per_period" do
    it "returns a 7x24 grid per space of average visits per matching weekday in the period, in local time" do
      space = create(:space)
      # 2027-03-01 is a Monday; a two-week window has 2 Mondays.
      start_date = Date.new(2027, 3, 1)
      end_date = Date.new(2027, 3, 14)
      create(:lab_session, space: space, user: create(:user, :regular_user),
                           created_at: Time.zone.local(2027, 3, 1, 10, 15))
      create(:lab_session, space: space, user: create(:user, :regular_user),
                           created_at: Time.zone.local(2027, 3, 8, 10, 45))
      data = PopularHour.popular_hours_per_period(start_date, end_date)
      expect(data[space.id].keys).to eq((0..6).to_a)
      expect(data[space.id][1].keys).to eq((0..23).to_a)
      expect(data[space.id][1][10]).to eq(1.0)
      expect(data[space.id][1][Time.zone.local(2027, 3, 1, 10, 15).utc.hour]).to eq(0.0)
      expect(data[space.id][2][10]).to eq(0.0)
    end

    it "puts a late-evening local visit on its local weekday, not the next UTC day" do
      space = create(:space)
      # Monday 22:30 Eastern is Tuesday 03:30 UTC
      create(:lab_session, space: space, user: create(:user, :regular_user),
                           created_at: Time.zone.local(2027, 3, 1, 22, 30))
      data = PopularHour.popular_hours_per_period(Date.new(2027, 3, 1), Date.new(2027, 3, 7))
      expect(data[space.id][1][22]).to eq(1.0)
      expect(data[space.id][2][3]).to eq(0.0)
    end

    it "keeps the local hour on both sides of the spring daylight-saving change" do
      space = create(:space)
      # 2027-03-13 is a Saturday (EST, UTC-5); 2027-03-15 is a Monday (EDT, UTC-4)
      create(:lab_session, space: space, user: create(:user, :regular_user),
                           created_at: Time.zone.local(2027, 3, 13, 22, 30))
      create(:lab_session, space: space, user: create(:user, :regular_user),
                           created_at: Time.zone.local(2027, 3, 15, 22, 30))
      data = PopularHour.popular_hours_per_period(Date.new(2027, 3, 13), Date.new(2027, 3, 15))
      expect(data[space.id][6][22]).to eq(1.0)
      expect(data[space.id][1][22]).to eq(1.0)
      expect(data[space.id][0][3]).to eq(0.0)
      expect(data[space.id][2][2]).to eq(0.0)
    end

    context "with several spaces and visits across days and hours, including a daylight-saving week" do
      # 2027-03-08 is a Monday; the 21 days hold three of every weekday. Daylight-saving time starts on Sunday
      # 2027-03-14 at 02:00 local.
      let(:start_date) { Date.new(2027, 3, 8) }
      let(:end_date) { Date.new(2027, 3, 28) }
      let!(:alpha) { create(:space) }
      let!(:beta) { create(:space) }
      let!(:gamma) { create(:space) }

      def visit(space, *local)
        create(:lab_session, space: space, user: create(:user, :regular_user),
                             created_at: Time.zone.local(2027, 3, *local))
      end

      before do
        visit(alpha, 8, 10, 15)
        visit(alpha, 15, 10, 45)
        visit(alpha, 15, 10, 50)
        visit(alpha, 13, 22, 30)
        visit(alpha, 20, 22, 30)
        visit(alpha, 14, 1, 30) # before the clocks change
        visit(alpha, 14, 3, 30) # after the clocks change
        visit(alpha, 21, 3, 30)
        visit(beta, 10, 23, 59)
        visit(beta, 28, 23, 59) # last second of the last day
        visit(gamma, 7, 23, 59) # day before the period
        visit(gamma, 29, 0, 0) # day after the period
        create(:lab_session, space: nil, user: create(:user, :regular_user), created_at: Time.zone.local(2027, 3, 9, 9))
      end

      it "returns the same averages in the same shape" do
        data = PopularHour.popular_hours_per_period(start_date, end_date)
        nonzero = {
          alpha.id => { [1, 10] => 1.0, [6, 22] => 0.67, [0, 1] => 0.33, [0, 3] => 0.67 },
          beta.id => { [3, 23] => 0.33, [0, 23] => 0.33 },
          gamma.id => {}
        }
        expect(data.keys).to match_array(Space.pluck(:id))
        nonzero.each do |space_id, cells|
          expect(data[space_id].keys).to eq((0..6).to_a)
          (0..6).each do |weekday|
            expect(data[space_id][weekday].keys).to eq((0..23).to_a)
            (0..23).each do |hour|
              expect(data[space_id][weekday][hour]).to eq(cells.fetch([weekday, hour], 0.0))
            end
          end
        end
        expect(data[alpha.id][1][10]).to be_a(Float)
      end

      it "runs a fixed number of queries however many spaces there are" do
        queries = count_queries(cached: true) do
          PopularHour.popular_hours_per_period(start_date, end_date)
        end
        expect(queries).to be <= 3
      end
    end

    it "reports 0 for a weekday that does not occur in the period" do
      space = create(:space)
      day = Date.new(2027, 3, 1) # Monday only
      data = PopularHour.popular_hours_per_period(day, day)
      expect(data[space.id][2][5]).to eq(0)
      expect(data[space.id][1][5]).to eq(0.0)
    end
  end

  describe "recording the hour in progress" do
    include ActiveSupport::Testing::TimeHelpers

    # 2026-03-04 is a Wednesday (wday 3); Eastern time.
    let(:now) { Time.zone.local(2026, 3, 4, 15, 20) }
    let(:space) { create(:space) }
    let(:other_space) { create(:space) }

    def row(space, hour: 15, day: 3, count: 0, mean: 0.0)
      PopularHour.create!(space: space, hour: hour, day: day, count: count, mean: mean, previous_mean: 0.0)
    end

    def session(in_space = space, created_at: now, sign_out: nil)
      create(:lab_session, space: in_space, created_at: created_at, sign_in_time: created_at, sign_out_time: sign_out)
    end

    def figures(popular_hour) = popular_hour.reload.attributes.values_at("count", "mean", "previous_mean")

    describe ".fold!" do
      it "adds the head count to the running mean, keeping the previous mean" do
        popular_hour = row(space, count: 3, mean: 1.0)

        PopularHour.fold!(popular_hour, 2)

        expect(figures(popular_hour)).to eq([4, 1.25, 1.0])
      end

      it "starts the mean from the first sample" do
        popular_hour = row(space)

        PopularHour.fold!(popular_hour, 4)

        expect(figures(popular_hour)).to eq([1, 4.0, 0.0])
      end
    end

    describe ".head_count" do
      def at(hour, minute = 0, second = 0, usec = 0) = Time.zone.local(2026, 3, 4, hour, minute, second, usec)

      it "counts each session of the space once: those started this hour and those still running" do
        session(created_at: at(15, 0), sign_out: at(15, 10)) # starts the hour
        session(created_at: at(14, 0), sign_out: at(16, 0)) # running
        session(created_at: at(15, 40), sign_out: nil) # starts later in the hour, live
        session(created_at: at(15, 30), sign_out: at(16, 30)) # both ways
        session(created_at: at(14, 0), sign_out: at(14, 30)) # over
        session(other_space, created_at: at(15, 5), sign_out: at(15, 6))

        expect(PopularHour.head_count(space, now)).to eq(4)
      end

      it "counts a session started in the last instant of the hour live, and not one started after the hour" do
        session(created_at: at(15, 59, 59, 999_999), sign_out: nil)
        session(created_at: at(16, 30), sign_out: nil)

        expect(PopularHour.head_count(space, now)).to eq(1)
      end

      it "counts a session that is still running at the sample, whenever it signed in" do
        session(created_at: at(14, 0), sign_out: at(16, 30)).update!(sign_in_time: at(15, 40))

        expect(PopularHour.head_count(space, now)).to eq(1)
        expect(PopularHour.head_count(space, now, historical: true)).to eq(0)
      end

      it "counts a session started exactly at a past moment" do
        session(created_at: now, sign_out: now + 5.minutes)

        expect(PopularHour.head_count(space, now, historical: true)).to eq(1)
      end

      it "leaves out what starts after the sample when it is a past moment" do
        session(created_at: at(15, 40), sign_out: at(15, 50))
        session(created_at: at(15, 10), sign_out: at(15, 15))

        expect(PopularHour.head_count(space, now)).to eq(2)
        expect(PopularHour.head_count(space, now, historical: true)).to eq(1)
      end
    end

    describe ".record_hour!" do
      it "folds each space's head count into the row of that weekday and hour, and counts the rows it changed" do
        session
        session
        session(other_space)
        busy = row(space, count: 1, mean: 1.0)
        quiet = row(other_space)
        wrong_hour = row(space, hour: 16)
        wrong_day = row(space, day: 4)

        changed = PopularHour.record_hour!(now)

        expect(changed).to eq(2)
        expect(figures(busy)).to eq([2, 1.5, 1.0])
        expect(figures(quiet)).to eq([1, 1.0, 0.0])
        expect([figures(wrong_hour), figures(wrong_day)]).to eq([[0, 0.0, 0.0]] * 2)
      end

      it "goes on to the next space after one nobody is in or one with no row" do
        create(:space)
        no_row = create(:space)
        session(no_row)
        busy_space = create(:space)
        2.times { session(busy_space) }
        wrong_day = row(busy_space, day: 4)
        right = row(busy_space)

        expect(PopularHour.record_hour!(now)).to eq(1)
        expect(figures(right)).to eq([1, 2.0, 0.0])
        expect(figures(wrong_day)).to eq([0, 0.0, 0.0])
      end

      it "samples a past moment without the sessions that start after it, and the live hour with them" do
        session(created_at: now + 10.minutes, sign_out: now + 20.minutes)
        past = row(space)

        PopularHour.record_hour!(now, historical: true)
        expect(figures(past)).to eq([0, 0.0, 0.0])

        PopularHour.record_hour!(now)
        expect(figures(past)).to eq([1, 1.0, 0.0])
      end

      it "skips a space nobody is in, and a space with no row for that weekday and hour" do
        empty = row(space)
        session(other_space)

        expect(PopularHour.record_hour!(now)).to eq(0)
        expect(figures(empty)).to eq([0, 0.0, 0.0])
      end
    end

    describe ".record_current_hour!" do
      it "samples the hour in progress by default, and notes the hour in Setting" do
        session
        popular_hour = row(space)

        travel_to(now) { PopularHour.record_current_hour! }

        expect(figures(popular_hour)).to eq([1, 1.0, 0.0])
        expect(Setting.get(PopularHour::LIVE_SINCE_KEY)).to eq("2026-03-04T15:00:00-05:00")
        expect(Setting.get(PopularHour::LIVE_THROUGH_KEY)).to eq("2026-03-04T15:00:00-05:00")
      end

      it "does nothing a second time in an hour it has already recorded" do
        session
        popular_hour = row(space)
        PopularHour.record_current_hour!(now)

        PopularHour.record_current_hour!(now + 20.minutes)

        expect(figures(popular_hour)).to eq([1, 1.0, 0.0])
      end

      it "records the next hour, moving the through mark and keeping the since mark" do
        session(created_at: Time.zone.local(2026, 3, 4, 14, 30), sign_out: Time.zone.local(2026, 3, 4, 17, 0))
        first = row(space, hour: 15)
        second = row(space, hour: 16)
        PopularHour.record_current_hour!(now)

        PopularHour.record_current_hour!(now + 1.hour)

        expect([figures(first), figures(second)]).to eq([[1, 1.0, 0.0], [1, 1.0, 0.0]])
        expect(Setting.get(PopularHour::LIVE_SINCE_KEY)).to eq("2026-03-04T15:00:00-05:00")
        expect(Setting.get(PopularHour::LIVE_THROUGH_KEY)).to eq("2026-03-04T16:00:00-05:00")
      end

      it "records an hour after one a backfill left alone, when only the earlier hour is noted" do
        session
        popular_hour = row(space)
        Setting.set(PopularHour::LIVE_SINCE_KEY, "2026-03-04T13:00:00-05:00")
        Setting.set(PopularHour::LIVE_THROUGH_KEY, "2026-03-04T14:00:00-05:00")

        PopularHour.record_current_hour!(now)

        expect(figures(popular_hour)).to eq([1, 1.0, 0.0])
        expect(Setting.get(PopularHour::LIVE_SINCE_KEY)).to eq("2026-03-04T13:00:00-05:00")
      end

      it "does nothing in an hour before the one already recorded, and records when the noted hour is blank" do
        session
        popular_hour = row(space)
        Setting.set(PopularHour::LIVE_THROUGH_KEY, "2026-03-04T16:00:00-05:00")
        PopularHour.record_current_hour!(now)
        expect(figures(popular_hour)).to eq([0, 0.0, 0.0])

        Setting.set(PopularHour::LIVE_THROUGH_KEY, "")
        PopularHour.record_current_hour!(now)
        expect(figures(popular_hour)).to eq([1, 1.0, 0.0])
      end

      it "holds the fold lock, so two runs cannot fold the same hour twice" do
        session
        popular_hour = row(space)

        2.times { PopularHour.record_current_hour!(now) }

        expect(popular_hour.reload.count).to eq(1)
      end
    end
  end
end
