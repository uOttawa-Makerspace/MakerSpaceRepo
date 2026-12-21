# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117130000_add_unique_index_to_equipment_options_name")

# CREATE INDEX CONCURRENTLY cannot run in a transaction, so this spec runs outside the transactional wrapper.
# It drops the index to create duplicates, rebuilds it afterwards and removes the rows it made.
RSpec.describe AddUniqueIndexToEquipmentOptionsName do
  self.use_transactional_tests = false

  let(:conn) { ActiveRecord::Base.connection }
  let(:index) { described_class::INDEX_NAME }
  let!(:first_id) { (EquipmentOption.maximum(:id) || 0) + 1 }

  before { conn.execute("DROP INDEX IF EXISTS #{index}") }

  after do
    EquipmentOption.where(id: first_id..).delete_all
    migrate(:up) unless found
  end

  def found = conn.indexes(:equipment_options).find { |i| i.name == index }

  def migrate(direction = :up)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def insert(name)
    now = Time.current
    EquipmentOption.insert_all!([{ name: name, created_at: now, updated_at: now }]).rows.flatten.first
  end

  def rows = conn.select_rows("SELECT * FROM equipment_options WHERE id >= #{first_id} ORDER BY id")

  it "refuses while a name is stored twice, naming the ids, and changes nothing" do
    ids = [insert("Laser"), insert("Laser")]
    insert("Mill")
    before_rows = rows

    expect { migrate }.to raise_error(UniqueIndexGuard::DuplicatesFound,
                                      /equipment_options has 1 group.*name=Laser -> ids #{ids.join(",")}\b/m)

    expect(found).to be_nil
    expect(rows).to eq(before_rows)
  end

  context "on clean data" do
    before do
      insert("Laser")
      insert("laser")
      insert(" Laser ")
      migrate
    end

    it "builds a valid unique index on the name" do
      expect(found).to have_attributes(unique: true, columns: %w[name])
      expect(found).to be_valid
    end

    it "refuses the exact name twice and allows another case or spacing" do
      expect { insert("Laser") }.to raise_error(ActiveRecord::RecordNotUnique)
      expect { insert("LASER") }.not_to raise_error
      expect { insert("Laser  ") }.not_to raise_error
    end

    it "removes the index on down, keeping every row" do
      before_rows = rows
      migrate(:down)
      expect(found).to be_nil
      expect(rows).to eq(before_rows)
    end

    it "is safe to run again" do
      expect { migrate }.not_to raise_error
      expect(found).to be_valid
    end
  end
end
