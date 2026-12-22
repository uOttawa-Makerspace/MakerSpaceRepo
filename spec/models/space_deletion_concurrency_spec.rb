# frozen_string_literal: true

require "rails_helper"

# A key saved while its space is being deleted, on real second connections with committed data. The deletion waits
# for the save, then sees the key. The foreign key would otherwise leave the key without a space.
RSpec.describe Space, "deletion while a key is being added", type: :model do
  self.use_transactional_tests = false

  let!(:space) { create(:space) }

  after do
    Key.where(number: 731).delete_all
    described_class.find_by(id: space.id)&.destroy
  end

  def wait_until_blocked_on_lock(release, timeout: 5)
    deadline = Time.current + timeout
    loop do
      blocked = ActiveRecord::Base.connection.select_value(
        "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
      ).to_i
      return if blocked.positive?
      if Time.current > deadline
        release << true
        raise "no backend became blocked"
      end

      Thread.pass
    end
  end

  it "is refused once the key is saved, and the key keeps its space" do
    paused = Queue.new
    resume = Queue.new
    adding = in_thread do
      Key.transaction do
        create(:key, :regular_key_type, :inventory_status, space: described_class.find(space.id), number: 731)
        paused << true
        ThreadPause.park(resume)
      end
    end
    ThreadPause.await(paused)
    deleting = in_thread { described_class.find(space.id).tap(&:destroy) }
    wait_until_blocked_on_lock(resume)
    resume << true
    adding.value

    expect(deleting.value.errors.full_messages).to eq(["Cannot delete record because dependent keys exist"])
    expect(Key.find_by(number: 731).space_id).to eq(space.id)
  end
end
