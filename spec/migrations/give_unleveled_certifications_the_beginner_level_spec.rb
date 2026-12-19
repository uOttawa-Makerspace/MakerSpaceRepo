# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261118150000_give_unleveled_certifications_the_beginner_level")

# PostgreSQL schema changes are transactional, so every example (the NOT NULL, the archive schema and the record
# table) is rolled back. The test database is built from db/schema.rb, which already has the column NOT NULL with
# its check, so each example first makes it nullable again and drops the check, as it was before the migration.
module UnleveledCertificationSpecHelpers
  def conn = ActiveRecord::Base.connection

  def make_level_nullable
    conn.execute("CREATE SCHEMA IF NOT EXISTS archive")
    conn.change_column_null(:certifications, :level, true)
    conn.remove_check_constraint(:certifications, name: "certifications_level_check")
  end

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
  end

  # Writes the stored value directly, as older rows hold it.
  def set_level(cert, level)
    conn.execute("UPDATE certifications SET level = #{conn.quote(level)} WHERE id = #{cert.id.to_i}")
  end

  def cert_with(level, training: create(:training))
    session = create(:training_session, training: training, level: "Beginner", user: create(:user, :staff))
    Certification.create!(user: create(:user, :regular_user), training_session: session, level: "Beginner")
                 .tap { |cert| set_level(cert, level) }
  end

  def write_level(cert, level) = conn.transaction(requires_new: true) { set_level(cert, level) }

  def stored = conn.select_rows("SELECT id, level, updated_at FROM certifications ORDER BY id")

  def record_exists? = conn.select_value("SELECT to_regclass('archive.certification_levels')::text").present?
end

RSpec.describe GiveUnleveledCertificationsTheBeginnerLevel do
  include UnleveledCertificationSpecHelpers

  before { make_level_nullable }

  let!(:unleveled) { [cert_with(nil), cert_with(nil)] }
  let!(:others) { [cert_with("Beginner"), cert_with("Intermediate"), cert_with("Advanced")] }
  let!(:before_up) { stored }

  describe "#up" do
    it "gives the certifications with no level the Beginner level and leaves every other row as it was" do
      migrate(:up)

      expected = before_up.map do |id, level, updated_at|
        [id, unleveled.map(&:id).include?(id) ? "Beginner" : level, updated_at]
      end
      expect(stored).to eq(expected)
    end

    it "records each relabeled certification's id and old level" do
      migrate(:up)

      expect(conn.select_rows("SELECT certification_id, level FROM archive.certification_levels ORDER BY 1"))
        .to eq(unleveled.map { |cert| [cert.id, nil] })
    end

    it "refuses a certification with no level or another level afterwards and still accepts every level" do
      migrate(:up)

      expect { write_level(others.first, nil) }.to raise_error(ActiveRecord::NotNullViolation, /level/)
      expect { write_level(others.first, "Expert") }
        .to raise_error(ActiveRecord::CheckViolation, /certifications_level_check/)
      %w[Beginner Intermediate Advanced].each do |level|
        expect { write_level(others.first, level) }.not_to raise_error
      end
    end

    it "stops, changing nothing, while a row holds a level outside the list" do
      set_level(others.first, "Expert")
      before = stored

      expect { conn.transaction(requires_new: true) { migrate(:up) } }
        .to raise_error(ValueCheckGuard::ValuesOutsideList, /certifications.level: "Expert" \(1\)/)
      expect(stored).to eq(before)
      expect(record_exists?).to be(false)
    end
  end

  describe "#down" do
    it "puts every old level back, makes the column nullable again without the check, and drops the record table" do
      migrate(:up)

      migrate(:down)

      expect(stored).to eq(before_up)
      expect(record_exists?).to be(false)
      expect { write_level(others.first, nil) }.not_to raise_error
      expect { write_level(others.first, "Expert") }.not_to raise_error
    end

    it "stops, changing nothing, when a relabeled certification was given another level since" do
      migrate(:up)
      set_level(unleveled.first, "Advanced")
      before = stored

      expect { migrate(:down) }.to raise_error(/1 relabeled certification\(s\) hold another level since/)
      expect(stored).to eq(before)
      expect(record_exists?).to be(true)
    end
  end
end

# A certification with no level, before and after: the profile showed it as Newbie and it did not count as the
# Beginner certification of its training; afterwards it shows and counts as Beginner.
RSpec.describe GiveUnleveledCertificationsTheBeginnerLevel, "on the holder's profile", type: :request do
  include UnleveledCertificationSpecHelpers
  include ContentSpecHelpers

  let(:training) { create(:training, name_en: "Lathe") }
  let(:cert) { cert_with(nil, training: training) }
  let(:user) { cert.user }

  before do
    make_level_nullable
    content_login!(user)
  end

  def lathe_row
    get user_path(user.username)
    Nokogiri::HTML(response.body).css("div.d-flex.flex-nowrap").find { |row| row.text.include?("Lathe") }.text.squish
  end

  it "shows and counts it as Beginner" do
    expect(lathe_row).to include("🐥 Newbie")
    expect(user.has_training?(training.id, "Beginner")).to be(false)

    migrate(:up)

    expect(lathe_row).to include("🦆 Beginner")
    expect(user.has_training?(training.id, "Beginner")).to be(true)
  end
end
