# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("spec/support/atomic_writes_scan")

# Stops half-written database changes from coming back. Reads app/ and lib/ with Prism and checks two things
# against spec/config/atomic_writes.yml:
#  - every method that calls deliver_now is listed (prefer deliver_later, after the commit);
#  - every method (or rake task) that makes two or more persisting writes on one path outside a transaction or lock
#    is listed. Branches of an if/case are alternatives, and a branch that returns ends its path.
# A write inside a loop body counts as two. A transaction opened per item protects it.
# Not seen by the scan: writes made by methods the method calls.
# The allowlist only shrinks: an entry that matches nothing fails.
RSpec.describe "Atomic writes guard" do
  let(:allowlist) { YAML.safe_load_file(Rails.root.join("spec/config/atomic_writes.yml"), symbolize_names: true) }
  let(:units) { AtomicWritesScan.units(Rails.root.to_s) }

  def keys(entries) = entries.map { |e| "#{e[:file]}##{e[:method]}" }

  def key(unit) = "#{unit.file}##{unit.name}"

  def report(problems, advice)
    (problems[:unlisted].map { |k| "#{k}: #{advice}" } +
      problems[:stale].map { |k| "#{k}: allowlist entry matches nothing now, delete it" } +
      problems[:repeated].map { |k| "#{k}: listed twice" }).join("\n")
  end

  it "scans the whole code base" do
    expect(units.size).to be > 1000
  end

  it "lists every deliver_now call site, with a reason" do
    problems = AtomicWritesScan.compare(units.select { |u| u.deliver_now.positive? }.map { |u| key(u) },
                                        keys(allowlist[:deliver_now]))
    expect(report(problems, "calls deliver_now: use deliver_later after the commit, or add an entry to " \
                            "spec/config/atomic_writes.yml with a reason after review")).to be_empty
  end

  it "lists every method with two or more writes outside a transaction, with a reason" do
    problems = AtomicWritesScan.compare(units.select { |u| u.writes >= 2 }.map { |u| key(u) },
                                        keys(allowlist[:multiple_writes]))
    expect(report(problems, "makes two or more writes outside a transaction: wrap them in one transaction, or add " \
                            "an entry to spec/config/atomic_writes.yml with a reason after review")).to be_empty
  end

  it "gives every entry a reason" do
    entries = allowlist.values.flatten
    expect(entries.select { |e| e[:reason].to_s.strip.empty? }).to be_empty
  end

  describe "the scan" do
    def writes_of(source) = AtomicWritesScan.units_in(source, "x.rb").to_h { |u| [u.name.delete_prefix("#"), u.writes] }

    it "counts two writes on one path" do
      expect(writes_of("def a; one.save!; two.update!(x: 1); end")).to eq("a" => 2)
    end

    it "does not count writes under a transaction or a lock" do
      source = "def a; transaction { one.save!; two.save! }; end\ndef b; with_lock { one.save!; two.save! }; end"
      expect(writes_of(source)).to eq("a" => 0, "b" => 0)
    end

    it "counts the branches of an if or case as alternatives" do
      source = "def a; if x; one.save; else; two.save; end; end\n" \
               "def b; case x; when 1 then one.save; else two.save; end; end"
      expect(writes_of(source)).to eq("a" => 1, "b" => 1)
    end

    it "ends the path at a branch that returns" do
      expect(writes_of("def a; if x; one.save; return; end; two.save; end")).to eq("a" => 1)
    end

    it "counts a write in a loop body as two, however many loop forms" do
      source = "def a; xs.each { |x| x.save }; end\ndef b; xs.find_each { |x| x.update(a: 1) }; end\n" \
               "def c; while x; x.save; end; end\ndef d; xs.each { |x| x.name; }; end"
      expect(writes_of(source)).to eq("a" => 2, "b" => 2, "c" => 2, "d" => 0)
    end

    it "does not count a loop inside a transaction, or a transaction per item" do
      source = "def a; transaction { xs.each { |x| x.save } }; end\n" \
               "def b; xs.each { |x| x.with_lock { x.save } }; end"
      expect(writes_of(source)).to eq("a" => 0, "b" => 0)
    end

    it "does not count hash deletes or file deletes" do
      expect(writes_of("def a; h.delete(:k); File.delete(p); one.save; end")).to eq("a" => 1)
    end

    it "names a rake task with its namespaces" do
      source = "namespace :a do\n namespace :b do\n task :one, [:x] => [:environment] do; end\n end\n" \
               " task two: :environment do; end\nend\ntask :three do; end"
      names = AtomicWritesScan.units_in(source, "t.rake").map(&:name)
      expect(names).to eq(["task a:b:one", "task a:two", "task three"])
    end

    it "keeps instance methods, class methods and same-named methods of two classes apart" do
      source = "class A; def x; end; def self.x; end; class << self; def y; end; end; end\n" \
               "module B; class C; def x; end; end; end\nclass D::E; define_method(:z) { one.save; two.save }; end"
      expect(AtomicWritesScan.units_in(source, "x.rb").map(&:name))
        .to eq(%w[A#x A.x A.y B::C#x D::E#z])
    end

    it "counts block-pass loops of a write, and other loop forms" do
      source = "def a; xs.each(&:save!); end\ndef b; xs.map(&:name); end\n" \
               "def c; xs.each_value { |x| x.destroy }; end\n" \
               "def d; xs.reduce(0) { |m, x| x.update(a: 1) }; end\ndef e; 3.times { Y.create(a: 1) }; end\n" \
               "def f; xs.select { |x| x.name }; end"
      expect(writes_of(source)).to include("a" => 2, "b" => 0, "c" => 2, "d" => 2, "e" => 2, "f" => 0)
    end

    it "counts the wider write names, send with a literal symbol and Model.delete(id)" do
      names = %w[destroy_all update_attribute find_or_create_by! create_or_find_by first_or_create update_counters
                 attach purge delete_by touch_all]
      source = names.map { |n| "def w_#{n}; x.#{n}(1); y.#{n}(1); end" }.join("\n") +
               "\ndef s; x.send(:save); y.public_send(:update, a: 1); end" \
               "\ndef d; Model.delete(1); Other.delete(2); end\ndef h; hash.delete(:a); hash.delete(:b); end"
      counts = writes_of(source)
      expect(counts.values_at(*names.map { |n| "w_#{n}" })).to all(eq(2))
      expect(counts).to include("s" => 2, "d" => 2, "h" => 0)
    end

    it "counts an insert or upsert of one row, and of many" do
      names = %w[insert insert! upsert insert_all insert_all! upsert_all]
      source = names.map { |n| "def w_#{n}; X.#{n}({ a: 1 }); Y.#{n}({ a: 2 }); end" }.join("\n")
      expect(writes_of(source).values).to eq([2] * names.size)
    end

    it "reports a new gap, a stale entry and a repeated entry" do
      problems = AtomicWritesScan.compare(%w[a#new a#old], %w[a#old b#gone b#gone])
      expect(problems).to eq(unlisted: %w[a#new], stale: %w[b#gone b#gone], repeated: %w[b#gone])
    end
  end
end
