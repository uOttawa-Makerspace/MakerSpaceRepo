# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving. Two repository saves add the same new equipment name at the
# same moment. The first inserts its option and parks before committing; the second cannot see that row, so its
# insert waits on the unique index. Once the first commits, the second must leave the name stored once and carry on
# with the rest of its transaction.
RSpec.describe EquipmentOption, ".add_missing under concurrency", type: :model do
  self.use_transactional_tests = false

  let!(:first_id) { (EquipmentOption.maximum(:id) || 0) + 1 }

  after { EquipmentOption.where(id: first_id..).delete_all }

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  it "stores a name added by two saves at once a single time and keeps the second save's other names" do
    parked = Queue.new
    resume = Queue.new
    one = in_thread do
      EquipmentOption.transaction do
        EquipmentOption.add_missing(["Racing Laser"])
        parked << true
        resume.pop(timeout: ThreadPause::PARKED_TIMEOUT)
      end
    end
    ThreadPause.await(parked)
    two = in_thread { EquipmentOption.transaction { EquipmentOption.add_missing(["Racing Laser", "Racing Mill"]) } }
    deadline = Time.current + 5
    Thread.pass until blocked_backends.positive? || !two.alive? || Time.current > deadline
    resume << true

    expect(one.value).not_to be_a(StandardError)
    expect(two.value).not_to be_a(StandardError)
    expect(EquipmentOption.where(id: first_id..).order(:id).pluck(:name)).to eq(["Racing Laser", "Racing Mill"])
  end

  it "reports a lost race as the name already taken and leaves an enclosing transaction usable" do
    create(:equipment_option, name: "Taken Laser")
    loser = EquipmentOption.new(name: "Taken Laser")

    EquipmentOption.transaction do
      expect(loser.save(validate: false)).to be(false)
      expect(loser.errors.details[:name]).to eq([{ error: :taken }])
      expect(EquipmentOption.where(id: first_id..).count).to eq(1)
    end
  end
end
