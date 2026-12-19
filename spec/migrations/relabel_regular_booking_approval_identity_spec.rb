# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261118150100_relabel_regular_booking_approval_identity")

# PostgreSQL schema changes are transactional, so every example (the check, the archive schema and the record table)
# is rolled back. The test database is built from db/schema.rb, which already has the check, so each example first
# drops it, as it was before the migration.
RSpec.describe RelabelRegularBookingApprovalIdentity do
  def conn = ActiveRecord::Base.connection

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
  end

  # Writes the stored value directly, as older rows hold it.
  def set_identity(request, identity)
    conn.execute("UPDATE user_booking_approvals SET identity = #{conn.quote(identity)} WHERE id = #{request.id.to_i}")
  end

  def request_with(identity)
    UserBookingApproval.create!(user: create(:user, :regular_user), identity: "Other", status: "approved",
                                comments: "c", date: Date.new(2025, 1, 1))
                       .tap { |request| set_identity(request, identity) }
  end

  def stored = conn.select_rows("SELECT id, identity, updated_at FROM user_booking_approvals ORDER BY id")

  def record_exists?
    conn.select_value("SELECT to_regclass('archive.user_booking_approval_identities')::text").present?
  end

  def write_identity(request, identity) = conn.transaction(requires_new: true) { set_identity(request, identity) }

  before do
    conn.execute("CREATE SCHEMA IF NOT EXISTS archive")
    conn.remove_check_constraint(:user_booking_approvals, name: "user_booking_approvals_identity_check")
  end

  let!(:regulars) { [request_with("Regular"), request_with("Regular")] }
  let!(:others) { %w[JMTS Staff GNG Other].map { |identity| request_with(identity) } + [request_with(nil)] }
  let!(:before_up) { stored }

  describe "#up" do
    it "gives the requests stored as Regular the identity Other and leaves every other row as it was" do
      migrate(:up)

      expected = before_up.map do |id, identity, updated_at|
        [id, regulars.map(&:id).include?(id) ? "Other" : identity, updated_at]
      end
      expect(stored).to eq(expected)
      expect(regulars.map { |request| request.reload.identity }).to eq(%w[Other Other])
    end

    it "records each relabeled request's id and old identity" do
      migrate(:up)

      recorded = conn.select_rows("SELECT user_booking_approval_id, identity " \
                                  "FROM archive.user_booking_approval_identities ORDER BY 1")
      expect(recorded).to eq(regulars.map { |request| [request.id, "Regular"] })
    end

    it "refuses 'Regular' and other text afterwards and still accepts the form's identities and NULL" do
      migrate(:up)

      ["Regular", ""].each do |identity|
        expect { write_identity(others.first, identity) }
          .to raise_error(ActiveRecord::CheckViolation, /user_booking_approvals_identity_check/)
      end
      [*UserBookingApproval::IDENTITIES, nil].each do |identity|
        expect { write_identity(others.first, identity) }.not_to raise_error
      end
    end

    it "stops, changing nothing, while a row holds another value outside the list" do
      set_identity(others.first, "Legacy")
      before = stored

      expect { conn.transaction(requires_new: true) { migrate(:up) } }
        .to raise_error(ValueCheckGuard::ValuesOutsideList, /user_booking_approvals.identity: "Legacy" \(1\)/)
      expect(stored).to eq(before)
      expect(record_exists?).to be(false)
    end
  end

  describe "#down" do
    it "puts every old identity back, drops the check and drops the record table" do
      migrate(:up)

      migrate(:down)

      expect(stored).to eq(before_up)
      expect(record_exists?).to be(false)
      expect { write_identity(others.first, "Legacy") }.not_to raise_error
    end

    it "stops, changing nothing, when a relabeled request was given another identity since" do
      migrate(:up)
      set_identity(regulars.first, "GNG")
      before = stored

      expect { migrate(:down) }
        .to raise_error(/1 relabeled booking access request\(s\) hold another identity since/)
      expect(stored).to eq(before)
      expect(record_exists?).to be(true)
    end
  end
end
