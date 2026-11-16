require "rails_helper"
require Rails.root.join("db/migrate/20261116100000_add_user_and_id_index_to_lab_sessions")

# CREATE/DROP INDEX CONCURRENTLY cannot run in a transaction, so this spec runs
# outside the transactional wrapper and leaves the schema's index set after.
RSpec.describe AddUserAndIdIndexToLabSessions do
  self.use_transactional_tests = false

  let(:conn) { ActiveRecord::Base.connection }

  def names = conn.indexes(:lab_sessions).map(&:name).sort

  def run(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  AFTER_UP = %w[index_lab_sessions_on_space_id index_lab_sessions_on_user_id index_lab_sessions_on_user_id_and_id].freeze
  AFTER_DOWN = %w[index_lab_sessions_on_space_id index_lab_sessions_on_user_id].freeze

  after { run(:up) }

  it "up, down, up: adds the user and id index, removes only it, then adds it again" do
    run(:up)
    expect(names).to eq(AFTER_UP)
    expect(conn.indexes(:lab_sessions).find { |i| i.name == "index_lab_sessions_on_user_id_and_id" }.columns).to eq(%w[user_id id])
    run(:down)
    expect(names).to eq(AFTER_DOWN)
    run(:up)
    expect(names).to eq(AFTER_UP)
  end

  it "builds over an existing valid copy of its index without error" do
    run(:up)
    expect { run(:up) }.not_to raise_error
    expect(names).to eq(AFTER_UP)
  end
end
