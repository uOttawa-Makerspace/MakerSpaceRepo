require "rails_helper"
require Rails.root.join("db/migrate/20261215130000_require_name_and_username_on_users")

# DDL is transactional in the test database, so each example puts both columns back to their
# nullable, unchecked state first and the rollback restores the real schema afterwards.
RSpec.describe RequireNameAndUsernameOnUsers do
  let(:connection) { ActiveRecord::Base.connection }
  let(:columns) { described_class::COLUMNS }

  before do
    columns.each do |column|
      connection.remove_check_constraint(:users, name: described_class.check_name(column))
      connection.change_column_null(:users, column, true)
    end
    User.reset_column_information
  end

  after { User.reset_column_information }

  def migrate(direction = :up)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def required?(column)
    !connection.columns(:users).find { |c| c.name == column }.null &&
      connection.check_constraint_exists?(:users, name: described_class.check_name(column))
  end

  def store(user, column, value)
    user.update_column(column, value) # rubocop:disable Rails/SkipsModelValidations -- a row stored before the constraint
  end

  it "refuses while any user, deleted ones too, has a NULL or blank name or username, and changes nothing" do
    store(create(:user, :regular_user), :name, nil)
    store(create(:user, :regular_user), :name, " \t\n")
    store(create(:user, :regular_user, deleted: true), :username, nil)
    untouched = create(:user, :regular_user)

    expect { migrate }
      .to raise_error(RuntimeError, /2 users rows have no usable name .*; 1 users rows have no usable username/)
    expect(columns.map { |column| required?(column) }).to eq([false, false])
    expect(User.unscoped.count).to eq(4)
    expect(User.unscoped.where(name: nil).count).to eq(1)
    expect(untouched.reload.name).to be_present
  end

  it "makes the database refuse a NULL or blank name or username afterwards" do
    user = create(:user, :regular_user)
    migrate

    expect(columns.map { |column| required?(column) }).to eq([true, true])
    refusals = [[:name, nil, ActiveRecord::NotNullViolation], [:name, "  ", ActiveRecord::CheckViolation],
                [:username, nil, ActiveRecord::NotNullViolation], [:username, "\t", ActiveRecord::CheckViolation]]
    refusals.each do |column, value, error|
      expect { connection.transaction(requires_new: true) { store(user, column, value) } }.to raise_error(error)
    end
  end

  it "rolls back to nullable columns without the checks, keeping every row, and runs again" do
    user = create(:user, :regular_user)
    migrate
    migrate(:down)

    expect(columns.map { |column| required?(column) }).to eq([false, false])
    expect(connection.check_constraint_exists?(:users, name: described_class.check_name("name"))).to be(false)
    expect(user.reload.attributes.slice("name", "username")).to eq(user.attributes.slice("name", "username"))
    expect { migrate }.not_to raise_error
    expect(columns.map { |column| required?(column) }).to eq([true, true])
  end
end
