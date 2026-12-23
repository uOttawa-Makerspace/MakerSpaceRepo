# frozen_string_literal: true

require "rails_helper"
require "open3"
require Rails.root.join("lib/mutation_check/changed_methods")

# Which methods a diff touches, named like mutant's subjects. The group is DefinitionFinder's too, so that mutant
# does not run every example of the namespace against each of its mutants.
RSpec.describe MutationCheck::ChangedMethods,
  mutant_expression: %w[MutationCheck::ChangedMethods* MutationCheck::DefinitionFinder*] do
  let(:root) { Dir.mktmpdir }
  let(:source) do
    <<~RUBY
      module Shop
        class Cart < Base
          LIMIT = 3

          def total
            items.sum
          end

          def self.find(id) = new(id)

          class << self
            def empty; end
          end

          def other.hello; end

          scope :open, -> { def inside; end }
        end
      end

      def loose; end
    RUBY
  end

  before do
    FileUtils.mkdir_p(File.join(root, "app/models"))
    File.write(File.join(root, "app/models/cart.rb"), source)
  end

  after { FileUtils.remove_entry(root) }

  def diff(*hunks, path: "app/models/cart.rb")
    "diff --git a/#{path} b/#{path}\nindex 1..2 100644\n--- a/#{path}\n+++ b/#{path}\n" +
      hunks.map { |hunk| "@@ -1 #{hunk} @@ class Cart\n+++ b/not/a/header\n" }.join
  end

  def changed(*hunks)
    described_class.new(diff: diff(*hunks), root: root).methods
  end

  def subjects(*hunks)
    changed(*hunks).map(&:subject)
  end

  it "names the instance method a changed line is in" do
    expect(subjects("+6")).to eq([ "Shop::Cart#total" ])
  end

  it "names singleton methods with a dot, written with self or inside class << self" do
    expect(subjects("+9", "+12")).to eq([ "Shop::Cart.find", "Shop::Cart.empty" ])
  end

  it "names a method with a dot after a class << self that is written inside another" do
    File.write(File.join(root, "app/models/cart.rb"), <<~RUBY)
      class Cart
        class << self
          class << self
          end

          def find = 1
        end
      end
    RUBY

    expect(subjects("+6")).to eq([ "Cart.find" ])
  end

  it "names nothing for a change outside every method" do
    expect(subjects("+3")).to be_empty
  end

  it "names each method once however many of its lines changed" do
    expect(subjects("+5", "+6,2")).to eq([ "Shop::Cart#total" ])
  end

  it "takes lines deleted inside a method as a change to it, and lines deleted after it as none" do
    expect(subjects("+5,0")).to eq([ "Shop::Cart#total" ])
    expect(subjects("+7,0")).to be_empty
  end

  it "marks the methods mutant cannot select: on another object, in a block, outside a class" do
    unmutable = changed("+1,21").reject(&:mutable).map(&:subject)

    expect(unmutable).to eq([ "Shop::Cart.hello", "Shop::Cart#inside", "#loose" ])
  end

  it "keeps both methods of one name when one of them is defined in a block" do
    File.write(File.join(root, "app/models/cart.rb"), <<~RUBY)
      module Totals
        class_methods do
          def total = 1
        end

        def total = 2
      end
    RUBY

    expect(changed("+1,7").map { |method| [ method.subject, method.mutable ] })
      .to eq([ [ "Totals#total", false ], [ "Totals#total", true ] ])
  end

  it "takes the text of a heredoc as part of an endless method" do
    File.write(File.join(root, "app/models/cart.rb"), <<~RUBY)
      class Cart
        def self.query = <<~SQL
          SELECT 1
        SQL

        def self.other = [ <<~SQL, 2 ].first
          SELECT 2
        SQL
      end
    RUBY

    expect(subjects("+3")).to eq([ "Cart.query" ])
    expect(subjects("+7")).to eq([ "Cart.other" ])
    expect(subjects("+5")).to be_empty
  end

  # A .gitattributes line or a developer's git settings must not hide a change.
  it "reads the changed lines whatever git is configured to show" do
    env = { "GIT_DIR" => nil, "GIT_WORK_TREE" => nil, "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_NOSYSTEM" => "1" }
    git = lambda do |*args|
      out, err, status = Open3.capture3(env, "git", *args, chdir: root)
      raise err unless status.success?

      out
    end
    git.call("init", "-q")
    git.call("add", "app")
    File.write(File.join(root, ".gitattributes"), "*.rb -diff\n")
    git.call("config", "diff.noprefix", "true")
    git.call("config", "diff.external", "true")
    git.call("config", "color.ui", "always")
    File.write(File.join(root, "app/models/cart.rb"), source.sub("items.sum", "items.count"))

    diff = git.call(*described_class::DIFF, "--", "app")

    expect(described_class.new(diff: diff, root: root).methods.map(&:subject)).to eq([ "Shop::Cart#total" ])
  end

  it "lists the changed files, without the deleted ones" do
    deleted = "diff --git a/lib/gone.rb b/lib/gone.rb\n--- a/lib/gone.rb\n+++ /dev/null\n@@ -1 +0,0 @@\n-x\n"
    text = "#{diff('+6')}#{deleted}"

    expect(described_class.new(diff: text, root: root).files).to eq([ "app/models/cart.rb" ])
  end

  it "reads each file of a diff and lists them by path, also when git was told another order" do
    File.write(File.join(root, "app/models/bag.rb"), "class Bag\n  def size = 1\nend\n")
    text = diff("+6") + diff("+2", path: "app/models/bag.rb")
    result = described_class.new(diff: text, root: root)

    expect(result.files).to eq(%w[app/models/bag.rb app/models/cart.rb])
    expect(result.methods.map { |method| [ method.subject, method.path ] })
      .to eq([ [ "Bag#size", "app/models/bag.rb" ], [ "Shop::Cart#total", "app/models/cart.rb" ] ])
  end

  it "takes lines deleted after a later line of a method as a change to it" do
    expect(subjects("+6,0")).to eq([ "Shop::Cart#total" ])
  end

  it "names a method defined twice once" do
    File.write(File.join(root, "app/models/cart.rb"), "class Cart\n  def total = 1\n  def total = 2\nend\n")

    expect(subjects("+2,2")).to eq([ "Cart#total" ])
  end

  it "names a class written from the top level, and a method after a nested class, by where they are" do
    File.write(File.join(root, "app/models/cart.rb"), <<~RUBY)
      class ::Cart
        def total = 1
      end

      module Shop
        class Item
        end

        def self.find = 2
      end
    RUBY

    expect(subjects("+1,10")).to eq([ "Cart#total", "Shop.find" ])
  end

  it "still takes a method as inside a block after a block nested in it" do
    File.write(File.join(root, "app/models/cart.rb"), <<~RUBY)
      module Totals
        class_methods do
          [ 1 ].each { |number| number }
          def total = 1
        end
      end
    RUBY

    expect(changed("+4").map(&:mutable)).to eq([ false ])
  end

  # git quotes a name with a quote or a backslash in it, even with core.quotepath off; the header of such a file is
  # not read, and neither may a line of its text that looks like one.
  it "does not take an added line for the path when git quoted the name in the header" do
    quoted = <<~'DIFF'
      diff --git "a/lib/od\"d.rb" "b/lib/od\"d.rb"
      --- "a/lib/od\"d.rb"
      +++ "b/lib/od\"d.rb"
      @@ -1 +1 @@
      -old
      +++ b/app/models/cart.rb
    DIFF

    expect(described_class.new(diff: quoted, root: root).files).to be_empty
  end

  it "names a method defined inside another one, as one mutant cannot select" do
    File.write(File.join(root, "app/models/cart.rb"), <<~RUBY)
      module Totals
        def self.included(base)
          base.class_eval do
            def total = 1
          end
        end
      end
    RUBY

    expect(changed("+4").map { |method| [ method.subject, method.mutable ] })
      .to eq([ [ "Totals.included", true ], [ "Totals#total", false ] ])
  end
end
