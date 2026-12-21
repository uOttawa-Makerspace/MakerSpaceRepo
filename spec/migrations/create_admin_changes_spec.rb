# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261220100000_create_admin_changes")

# DDL is transactional in PostgreSQL: each example runs the migration inside its transaction.
RSpec.describe CreateAdminChanges do
  let(:connection) { ActiveRecord::Base.connection }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
    AdminChange.reset_column_information
  end

  it "goes down and up cleanly while the table is empty" do
    migrate(:down)
    expect(connection.table_exists?(:admin_changes)).to be(false)
    migrate(:up)
    expect(connection.table_exists?(:admin_changes)).to be(true)
    expect(connection.foreign_keys(:admin_changes).map(&:column)).to contain_exactly("subject_id", "actor_id")
  end

  it "refuses to go down while the table holds history, and changes nothing" do
    change = AdminChange.record!(:account_locked, subject: create(:user), actor: nil)
    expect { migrate(:down) }.to raise_error(ActiveRecord::IrreversibleMigration, /1 row\(s\) of change history/)
    expect(AdminChange.pluck(:id)).to eq([change.id])
  end
end
