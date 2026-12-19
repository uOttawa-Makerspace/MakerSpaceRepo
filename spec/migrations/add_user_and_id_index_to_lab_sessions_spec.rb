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

  # Methods, not constants: a constant in a describe block is defined at the top level and would replace another
  # migration spec's constant of the same name.
  let(:after_up) { %w[index_lab_sessions_on_space_id index_lab_sessions_on_user_id index_lab_sessions_on_user_id_and_id] }
  let(:after_down) { %w[index_lab_sessions_on_space_id index_lab_sessions_on_user_id] }

  after { run(:up) }

  it "up, down, up: adds the user and id index, removes only it, then adds it again" do
    run(:up)
    expect(names).to eq(after_up)
    expect(conn.indexes(:lab_sessions).find { |i| i.name == "index_lab_sessions_on_user_id_and_id" }.columns).to eq(%w[user_id id])
    run(:down)
    expect(names).to eq(after_down)
    run(:up)
    expect(names).to eq(after_up)
  end

  it "builds over an existing valid copy of its index without error" do
    run(:up)
    expect { run(:up) }.not_to raise_error
    expect(names).to eq(after_up)
  end
end
