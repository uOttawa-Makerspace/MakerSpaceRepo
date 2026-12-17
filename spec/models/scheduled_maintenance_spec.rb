# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "scheduled maintenance" do
  include ActiveSupport::Testing::TimeHelpers

  describe PopularHour, ".record_current_hour!" do
    let(:space) { create(:space) }
    # 2026-03-04 is a Wednesday (wday 3); 15:50 Eastern is 19:50 UTC, so a UTC reading would pick another hour.
    let(:now) { Time.find_zone("America/New_York").local(2026, 3, 4, 15, 50) }

    def row(hour: 15, day: 3)
      PopularHour.find_or_create_by!(space_id: space.id, hour: hour, day: day)
    end

    it "folds the people present into the mean of the local weekday and hour, once per call" do
      popular = row
      popular.update!(count: 1, mean: 4.0)
      create(:lab_session, space: space, sign_in_time: now - 10.minutes, sign_out_time: now + 1.hour, created_at: now - 10.minutes)

      PopularHour.record_current_hour!(now)

      popular.reload
      expect([popular.count, popular.mean, popular.previous_mean]).to eq([2, 2.5, 4.0])
      expect(PopularHour.where(space_id: space.id).where.not(id: popular.id).pluck(:count).uniq - [0, nil]).to be_empty
    end

    it "folds an hour once when the task runs twice in it" do
      popular = row
      create(:lab_session, space: space, sign_in_time: now - 10.minutes, sign_out_time: now + 1.hour, created_at: now - 10.minutes)

      PopularHour.record_current_hour!(now)
      PopularHour.record_current_hour!(now + 3.minutes)

      expect(popular.reload.count).to eq(1)
    end

    it "folds the next hour after an earlier one was recorded" do
      popular = row
      next_hour = row(hour: 16)
      create(:lab_session, space: space, sign_in_time: now - 10.minutes, sign_out_time: now + 2.hours, created_at: now - 10.minutes)

      PopularHour.record_current_hour!(now)
      PopularHour.record_current_hour!(now + 1.hour)

      expect([popular.reload.count, next_hour.reload.count]).to eq([1, 1])
    end

    it "leaves a space with nobody in it alone" do
      popular = row
      PopularHour.record_current_hour!(now)
      expect(popular.reload.count).to eq(0)
    end

    it "defaults to the current time in Time.zone" do
      popular = row
      create(:lab_session, space: space, sign_in_time: now - 5.minutes, sign_out_time: now + 1.hour, created_at: now - 5.minutes)
      travel_to(now) { PopularHour.record_current_hour! }
      expect(popular.reload.count).to eq(1)
    end
  end

  describe PrinterSession, ".clear_in_use!" do
    it "releases the printers in use and reports how many; a second run releases none" do
      busy = create(:printer_session, in_use: true)
      free = create(:printer_session, in_use: false)

      expect(described_class.clear_in_use!).to eq(1)
      expect(busy.reload.in_use).to be(false)
      expect(free.reload.in_use).to be(false)
      expect(described_class.clear_in_use!).to eq(0)
    end
  end

  describe Program, ".refresh_volunteer_activity!",
    mutant_expression: ["Program.refresh_volunteer_activity!", "Program.set_volunteer_activity!"] do
    def volunteer(last_seen_at:, active:)
      user = create(:user, :regular_user, last_seen_at: last_seen_at)
      create(:program, :volunteer_program, user: user, active: active)
    end

    it "deactivates volunteers unseen for two months or never seen, and reactivates those seen since" do
      stale = volunteer(last_seen_at: 3.months.ago, active: true)
      never = volunteer(last_seen_at: nil, active: true)
      back = volunteer(last_seen_at: 1.week.ago, active: false)
      kept = volunteer(last_seen_at: 1.week.ago, active: true)

      described_class.refresh_volunteer_activity!

      expect([stale, never, back, kept].map { |p| p.reload.active }).to eq([false, false, true, true])
    end

    it "changes nothing on a second run and leaves other programs alone" do
      other = create(:program, :development_program, user: create(:user, :regular_user, last_seen_at: 1.year.ago), active: true)
      volunteer(last_seen_at: 3.months.ago, active: true)
      described_class.refresh_volunteer_activity!

      expect { described_class.refresh_volunteer_activity! }.not_to(change { Program.pluck(:id, :active, :updated_at) })
      expect(other.reload.active).to be(true)
    end

    it "runs two set-based updates however many volunteers there are" do
      4.times { volunteer(last_seen_at: 3.months.ago, active: true) }
      4.times { volunteer(last_seen_at: 1.week.ago, active: false) }

      updates = []
      counter = ->(*, payload) { updates << payload[:sql] if payload[:sql].start_with?("UPDATE") }
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { described_class.refresh_volunteer_activity! }

      expect(updates.size).to eq(2)
    end

    it "treats a volunteer last seen six weeks ago as active and one last seen ten weeks ago as inactive" do
      now = Time.current.change(usec: 0)
      recent = volunteer(last_seen_at: now - 6.weeks, active: false)
      lapsed = volunteer(last_seen_at: now - 10.weeks, active: true)

      described_class.refresh_volunteer_activity!(now)

      expect([recent, lapsed].map { |p| p.reload.active }).to eq([true, false])
    end

    it "counts a volunteer last seen exactly two months ago as active" do
      now = Time.current.change(usec: 0)
      edge = volunteer(last_seen_at: now - 2.months, active: false)

      described_class.refresh_volunteer_activity!(now)

      expect(edge.reload.active).to be(true)
    end

    it "treats a volunteer program with no activity recorded like an inactive or an active one" do
      now = Time.current.change(usec: 0)
      stale = volunteer(last_seen_at: now - 3.months, active: true)
      seen = volunteer(last_seen_at: now - 1.week, active: true)
      [stale, seen].each { |program| program.update!(active: nil) }

      described_class.refresh_volunteer_activity!(now)

      expect([stale, seen].map { |p| p.reload.active }).to eq([false, true])
    end

    it "stamps the given time on the programs it deactivates and on those it reactivates" do
      now = Time.current.change(usec: 0)
      stale = volunteer(last_seen_at: now - 3.months, active: true)
      back = volunteer(last_seen_at: now - 1.week, active: false)

      described_class.refresh_volunteer_activity!(now)

      expect([stale, back].map { |p| p.reload.updated_at }).to eq([now, now])
    end

    it "leaves the other programs of a seen or unseen user as they are" do
      now = Time.current.change(usec: 0)
      seen_user = create(:user, :regular_user, last_seen_at: now - 1.week)
      unseen_user = create(:user, :regular_user, last_seen_at: now - 1.year)
      idle = create(:program, :development_program, user: seen_user, active: false)
      busy = create(:program, :development_program, user: unseen_user, active: true)

      described_class.refresh_volunteer_activity!(now)

      expect([idle, busy].map { |p| p.reload.active }).to eq([false, true])
    end

    it "stamps updated_at only on the programs it changes and skips deleted users" do
      changed = volunteer(last_seen_at: 3.months.ago, active: true)
      unchanged = volunteer(last_seen_at: 1.week.ago, active: true)
      gone = volunteer(last_seen_at: 3.months.ago, active: true)
      gone.user.update_columns(deleted: true)
      before = unchanged.reload.updated_at

      described_class.refresh_volunteer_activity!

      expect(changed.reload.updated_at).to be > before
      expect(unchanged.reload.updated_at).to eq(before)
      expect(Program.find(gone.id).active).to be(true)
    end
  end

  describe Program, ".refresh_volunteer_task_activity!",
    mutant_expression: ["Program.refresh_volunteer_task_activity!", "Program.set_volunteer_activity!"] do
    it "stamps the given time on the volunteer programs it changes" do
      now = Time.current.change(usec: 0)
      doing = create(:user, :volunteer_with_volunteer_program)
      idle = create(:user, :volunteer_with_volunteer_program)
      task = create(:volunteer_task, status: "completed")
      create(:volunteer_task_join, :completed, volunteer_task: task, user: doing)
      doing_program = doing.programs.find_by(program_type: Program::VOLUNTEER)
      idle_program = idle.programs.find_by(program_type: Program::VOLUNTEER)
      doing_program.update!(active: false)
      idle_program.update!(active: true)

      described_class.refresh_volunteer_task_activity!(now)

      expect([doing_program, idle_program].map { |p| p.reload.slice(:active, :updated_at).values })
        .to eq([[true, now], [false, now]])
    end
  end
end
