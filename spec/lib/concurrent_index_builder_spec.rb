require "rails_helper"
require Rails.root.join("lib/concurrent_index_builder")

# CREATE INDEX CONCURRENTLY cannot run in a transaction, so this spec runs
# outside the transactional wrapper on its own scratch tables, which are
# (re)created before and dropped after every example, however it ends.
RSpec.describe ConcurrentIndexBuilder do
  self.use_transactional_tests = false

  let(:conn) { ActiveRecord::Base.connection }
  let(:index) { "index_cib_scratch_on_val" }
  let(:builder) do
    Class.new(ActiveRecord::Migration[8.1]) do
      include ConcurrentIndexBuilder
      disable_ddl_transaction!
    end.new
  end

  before do
    conn.create_table(:cib_scratch, force: true) do |t|
      t.integer :val
      t.text :txt
      t.integer :num
    end
    conn.create_table(:cib_other, force: true) { |t| t.integer :val }
    conn.execute("INSERT INTO cib_scratch (val) VALUES (1), (1)")
    conn.execute("INSERT INTO cib_other (val) VALUES (1), (1)")
  end

  after do
    conn.drop_table(:cib_scratch, if_exists: true)
    conn.drop_table(:cib_other, if_exists: true)
  end

  def build(columns = :val, **options)
    ActiveRecord::Migration.suppress_messages { builder.add_index_concurrently(:cib_scratch, columns, name: index, **options) }
  end

  def found(table = :cib_scratch, name = index)
    conn.indexes(table).find { |i| i.name == name }
  end

  def oid(name = index)
    conn.select_value("SELECT '#{name}'::regclass::oid")
  end

  def mismatch(pattern = nil)
    raise_error(ConcurrentIndexBuilder::IndexDefinitionMismatch, *pattern)
  end

  it "builds a missing index" do
    expect(found).to be_nil
    build
    expect(found).to be_valid
    expect(found.columns).to eq(["val"])
    expect(found.unique).to be(false)
  end

  it "builds a unique index when asked" do
    conn.execute("DELETE FROM cib_scratch")
    build(:val, unique: true)
    expect(found.unique).to be(true)
  end

  it "keeps a valid plain index that matches, same oid" do
    build(%i[val num])
    before_oid = oid
    build(%i[val num])
    expect(found).to be_valid
    expect(oid).to eq(before_oid)
  end

  it "rebuilds an INVALID leftover from an interrupted build, as a valid one" do
    # a UNIQUE concurrent build over duplicate values fails and leaves INVALID
    expect { conn.execute("CREATE UNIQUE INDEX CONCURRENTLY #{index} ON cib_scratch (val)") }
      .to raise_error(ActiveRecord::RecordNotUnique)
    expect(found).not_to be_valid
    build
    expect(found).to be_valid
    expect(found.unique).to be(false)
  end

  describe "a valid index of that name that is not the requested plain one" do
    it "raises for a partial index" do
      conn.add_index :cib_scratch, :val, name: index, where: "val > 0"
      expect { build }.to mismatch(/where \(val > 0\)/)
    end

    it "raises for an index with include" do
      conn.add_index :cib_scratch, :val, name: index, include: :txt
      expect { build }.to mismatch(/include \(txt\)/)
    end

    it "raises for an expression index" do
      conn.execute("CREATE INDEX #{index} ON cib_scratch (lower(txt))")
      expect { build }.to mismatch(/expression/)
    end

    it "raises for a descending order" do
      conn.add_index :cib_scratch, :val, name: index, order: { val: :desc }
      expect { build }.to mismatch(/order/)
    end

    it "raises for an opclass" do
      conn.add_index :cib_scratch, :txt, name: index, opclass: :text_pattern_ops
      expect { build(:txt) }.to mismatch(/opclass/)
    end

    it "raises when it is unique and the request is not, and the reverse" do
      conn.execute("DELETE FROM cib_scratch")
      conn.add_index :cib_scratch, :val, name: index, unique: true
      expect { build }.to mismatch(/unique/)
      conn.remove_index :cib_scratch, name: index
      conn.add_index :cib_scratch, :val, name: index
      expect { build(:val, unique: true) }.to mismatch(/not the requested unique/)
    end

    it "raises for other columns, or the same columns in another order" do
      conn.add_index :cib_scratch, :id, name: index
      expect { build }.to mismatch(/\(id\).*\(val\)/)
      conn.remove_index :cib_scratch, name: index
      conn.add_index :cib_scratch, %i[num val], name: index
      expect { build(%i[val num]) }.to mismatch
    end

    it "raises for nulls not distinct, naming it" do
      conn.execute("DELETE FROM cib_scratch")
      conn.add_index :cib_scratch, :val, name: index, unique: true, nulls_not_distinct: true
      expect { build(:val, unique: true) }.to mismatch(/exists as unique btree \(val\) nulls not distinct, not the requested/)
    end

    it "lists every extra in a fixed order" do
      conn.add_index :cib_scratch, :val, name: index, where: "val > 0", include: :txt, order: { val: :desc }
      expect { build }.to mismatch(/btree \(val\) where \(val > 0\) include \(txt\) order desc, not the requested/)
    end

    it "raises for another access method" do
      conn.execute("CREATE INDEX #{index} ON cib_scratch USING hash (val)")
      expect { build }.to mismatch(/hash/)
    end
  end

  it "raises when the name is used by an index on another table, and builds nothing" do
    conn.add_index :cib_other, :val, name: index
    expect { build }.to mismatch(/cib_other/)
    expect(found).to be_nil
  end

  it "raises when the name is the table's primary-key index, which indexes() does not list" do
    expect { ActiveRecord::Migration.suppress_messages { builder.add_index_concurrently(:cib_scratch, :id, name: "cib_scratch_pkey") } }
      .to mismatch(/primary-key\/constraint index \(hidden from indexes\(\)\)/)
  end

  it "keeps a matching index when the table is given schema-qualified" do
    qualified = "public.cib_scratch"
    ActiveRecord::Migration.suppress_messages { builder.add_index_concurrently(qualified, :val, name: index) }
    before_oid = oid
    ActiveRecord::Migration.suppress_messages { builder.add_index_concurrently(qualified, :val, name: index) }
    expect(oid).to eq(before_oid)
  end

  it "raises for a column collation, which IndexDefinition does not report" do
    conn.execute(%(CREATE INDEX #{index} ON cib_scratch (txt COLLATE "C")))
    expect { build(:txt) }.to mismatch(/collation differs/)
  end

  it "raises when the name is used by a sequence" do
    conn.execute("CREATE SEQUENCE #{index}")
    expect { build }.to mismatch(/relkind S/)
    expect(found).to be_nil
  ensure
    conn.execute("DROP SEQUENCE IF EXISTS #{index}")
  end

  it "raises ArgumentError for any other keyword" do
    expect { builder.add_index_concurrently(:cib_scratch, :val, name: index, where: "val > 0") }.to raise_error(ArgumentError)
    expect { builder.add_index_concurrently(:cib_scratch, :val, name: index, algorithm: :default) }.to raise_error(ArgumentError)
    expect { builder.add_index_concurrently(:cib_scratch, :val, name: index, if_not_exists: false) }.to raise_error(ArgumentError)
    expect { builder.add_index_concurrently(:cib_scratch, :val) }.to raise_error(ArgumentError)
  end

  it "raises ArgumentError when reverting" do
    migration = Class.new(ActiveRecord::Migration[8.1]) do
      include ConcurrentIndexBuilder
      disable_ddl_transaction!
      def change = add_index_concurrently(:cib_scratch, :val, name: "index_cib_scratch_on_val")
    end
    expect { ActiveRecord::Migration.suppress_messages { migration.new.migrate(:down) } }.to raise_error(ArgumentError, /reverted/)
    expect(found).to be_nil
  end
end

# Whether an index is a plain btree, from the index definition alone (no database needed).
RSpec.describe ConcurrentIndexBuilder, "#plain?" do
  let(:definition) { Struct.new(:columns, :using, :where, :include, :orders, :opclasses, :nulls_not_distinct) }
  let(:builder) { Class.new { include ConcurrentIndexBuilder }.new }

  def plain?(**overrides)
    attrs = { columns: ["val"], using: :btree, where: nil, include: nil, orders: {}, opclasses: {}, nulls_not_distinct: nil }
    builder.send(:plain?, definition.new(*attrs.merge(overrides).values))
  end

  it "is true for a btree on plain columns, however the empty options are spelled" do
    expect(plain?).to be(true)
    expect(plain?(using: nil)).to be(true)
    expect(plain?(using: "btree")).to be(true)
    expect(plain?(include: [], orders: nil, opclasses: nil)).to be(true)
    expect(plain?(include: false, orders: [], opclasses: false)).to be(true)
    expect(plain?(nulls_not_distinct: false)).to be(true)
  end

  it "is false for an expression index, whose columns are a string" do
    expect(plain?(columns: "lower(txt)")).to be(false)
  end

  it "is false for any other access method" do
    expect(plain?(using: :hash)).to be(false)
    expect(plain?(using: "gin")).to be(false)
  end

  it "is false for a partial index, even one with an empty condition string" do
    expect(plain?(where: "val > 0")).to be(false)
    expect(plain?(where: "")).to be(false)
  end

  it "is false when any of include, orders or opclasses is present" do
    expect(plain?(include: ["txt"])).to be(false)
    expect(plain?(orders: { "val" => :desc })).to be(false)
    expect(plain?(opclasses: { "txt" => "text_pattern_ops" })).to be(false)
  end

  it "is false for nulls not distinct" do
    expect(plain?(nulls_not_distinct: true)).to be(false)
  end
end
