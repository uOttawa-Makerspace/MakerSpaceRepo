# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261223100000_allow_volunteer_hours_corrected_admin_changes")

# DDL is transactional in PostgreSQL: each example runs the migration inside its transaction.
RSpec.describe AllowVolunteerHoursCorrectedAdminChanges do
  let(:connection) { ActiveRecord::Base.connection }
  let!(:member) { create(:user) }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  # The actions the constraint allows; PostgreSQL words the same constraint differently after a schema load.
  def allowed_actions
    checks = connection.check_constraints(:admin_changes)
    constraint = checks.find { |check| check.name == "admin_changes_action_check" }
    constraint.expression.scan(/'(\w+)'/).flatten
  end

  # A row written past the model, so the database alone judges the action. The savepoint keeps a refused insert
  # from ending the example's transaction.
  def insert(action)
    AdminChange.transaction(requires_new: true) do
      AdminChange.insert!({ subject_id: member.id, action: action, details: {}, occurred_at: Time.current })
    end
  end

  # Later migrations widen the list further, so this one is compared with its own two lists.
  it "goes down to the earlier list and up again while no correction is recorded" do
    earlier = described_class::EARLIER_ACTIONS
    expect(allowed_actions).to match_array(AdminChange::ACTIONS | ["volunteer_hours_corrected"])

    migrate(:down)
    expect(allowed_actions).to match_array(earlier)
    expect { insert("volunteer_hours_corrected") }.to raise_error(ActiveRecord::StatementInvalid)
    expect { insert("account_locked") }.to change(AdminChange, :count).by(1)

    migrate(:up)
    expect(allowed_actions).to match_array(earlier + ["volunteer_hours_corrected"])
    expect { insert("volunteer_hours_corrected") }.to change(AdminChange, :count).by(1)
  end

  it "refuses to go down while a correction is recorded, and changes nothing" do
    insert("volunteer_hours_corrected")
    before = allowed_actions
    refusal = /1 row\(s\) of corrected volunteer hours/
    expect { migrate(:down) }.to raise_error(ActiveRecord::IrreversibleMigration, refusal)
    expect(allowed_actions).to eq(before)
    expect(AdminChange.count).to eq(1)
  end
end
