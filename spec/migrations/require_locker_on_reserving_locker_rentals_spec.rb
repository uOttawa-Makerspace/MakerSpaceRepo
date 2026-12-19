require "rails_helper"
require Rails.root.join("db/migrate/20261218100000_require_locker_on_reserving_locker_rentals")

# DDL is transactional in the test database, so each example drops the check first and the rollback restores the
# real schema afterwards.
RSpec.describe RequireLockerOnReservingLockerRentals do
  let(:connection) { ActiveRecord::Base.connection }

  before { connection.remove_check_constraint(:locker_rentals, name: described_class::CHECK_NAME) }

  def migrate(direction = :up)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def check_exists?
    connection.check_constraint_exists?(:locker_rentals, name: described_class::CHECK_NAME)
  end

  def without_locker(rental)
    connection.execute("UPDATE locker_rentals SET locker_id = NULL WHERE id = #{rental.id}")
  end

  it "refuses while a reserving rental has no locker, naming its id, and keeps every row" do
    bad = create(:locker_rental, :active)
    without_locker(bad)
    create(:locker_rental, :active)

    expect { migrate }.to raise_error(RuntimeError, /1 locker_rentals rows .* without a locker \(ids #{bad.id}\)/)
    expect(check_exists?).to be(false)
    expect(LockerRental.count).to eq(2)
    expect(LockerRental.where(locker_id: nil).pluck(:id)).to eq([bad.id])
  end

  it "accepts rentals under review or cancelled without a locker, and refuses a new reserving one afterwards" do
    reviewing = create(:locker_rental)
    without_locker(reviewing)
    create(:locker_rental, :active)
    migrate

    expect(check_exists?).to be(true)
    expect(LockerRental.count).to eq(2)
    validated = "SELECT convalidated FROM pg_constraint WHERE conname = '#{described_class::CHECK_NAME}'"
    expect(connection.select_value(validated)).to be(true)
    expect do
      connection.transaction(requires_new: true) do
        without_locker(LockerRental.where(state: "active").first)
      end
    end.to raise_error(ActiveRecord::StatementInvalid, /locker_rentals_reserved_has_locker_check/)
  end

  it "rolls back to no check, and runs again" do
    migrate
    migrate(:down)
    expect(check_exists?).to be(false)
    expect { migrate }.not_to raise_error
    expect(check_exists?).to be(true)
  end
end
