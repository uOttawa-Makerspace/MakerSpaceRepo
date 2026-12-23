# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving. Two requests write a setting that has no row yet. The first
# writes it and parks before committing; the second cannot see that row, so its insert waits on the unique index.
# Once the first commits, the second must find the row and save its own value in it.
RSpec.describe LockerOption, "written twice at once", type: :model do
  self.use_transactional_tests = false

  let!(:first_id) { (LockerOption.maximum(:id) || 0) + 1 }

  after { LockerOption.where(id: first_id..).delete_all }

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  it "keeps a write when another first write is stored between its statements" do
    landed = false
    writer = Thread.current
    other_write = lambda do |*, payload|
      next if landed || Thread.current != writer || !payload[:sql].include?('"locker_options"')

      landed = true
      race_thread { LockerOption.lockers_enabled = false }.value
    end

    ActiveSupport::Notifications.subscribed(other_write, "sql.active_record") { LockerOption.lockers_enabled = true }

    expect(landed).to be(true)
    expect(LockerOption.where(id: first_id..).pluck(:name, :value)).to eq([%w[lockers_enabled t]])
  end

  it "is stored in one row holding the later value" do
    parked = Queue.new
    resume = Queue.new
    one = in_thread do
      LockerOption.transaction do
        LockerOption.lockers_enabled = true
        parked << true
        ThreadPause.park(resume)
      end
    end
    ThreadPause.await(parked)
    two = in_thread { LockerOption.lockers_enabled = false }
    deadline = Time.current + 5
    Thread.pass until blocked_backends.positive? || !two.alive? || Time.current > deadline
    resume << true

    expect(one.value).not_to be_a(StandardError)
    expect(two.value).not_to be_a(StandardError)
    expect(LockerOption.where(id: first_id..).pluck(:name, :value)).to eq([%w[lockers_enabled f]])
  end
end
