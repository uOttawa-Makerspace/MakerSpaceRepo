# frozen_string_literal: true

require "prism"
require_relative "definition_finder"

module MutationCheck
  # The methods that a diff touches, named the way mutant names its subjects ("A::B#call", "A::B.find"). Used by
  # bin/mutant-changed, which runs without Rails. The diff is `git diff --unified=0` of Ruby files; the files are
  # read as they are now, under `root`.
  #
  # A method is `mutable` when mutant can select it: mutant passes over a method defined inside a block (a concern's
  # class_methods or included block, Data.define do, ...), one outside any class or module, and one defined on an
  # object that is not the class itself.
  class ChangedMethods
    Definition = Struct.new(:subject, :path, :lines, :mutable, keyword_init: true)

    # What bin/mutant-changed runs git with, before the merge base and the paths. The last options keep a
    # .gitattributes line or a developer's git settings from hiding or renaming what changed.
    DIFF = %w[diff --unified=0 --find-renames --diff-filter=AMR --text --no-color --no-ext-diff --no-textconv
      --src-prefix=a/ --dst-prefix=b/].freeze

    NEW_FILE = %r{^\+\+\+ b/(?<path>.+?)\t?$}
    HUNK = /^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@/

    def initialize(diff:, root:)
      @hunks = self.class.hunks(diff)
      @root = root
    end

    def files
      @hunks.keys.sort
    end

    def methods
      files.flat_map { |path| touched_in(path) }.uniq { |definition| [ definition.subject, definition.mutable ] }
    end

    # { path => [[first new line, number of new lines]] }; 0 new lines means lines were only deleted after the first.
    # A deleted file has no new path, so it is not listed.
    def self.hunks(diff)
      diff.split(/^(?=diff --git )/).each_with_object({}) do |section, found|
        path = section.split(/^@@ /, 2).first[NEW_FILE, :path]
        found[path] = section.scan(HUNK).map { |start, count| [ start.to_i, (count || 1).to_i ] } if path
      end
    end

    def self.definitions(source, path)
      finder = DefinitionFinder.new(path)
      Prism.parse(source).value.accept(finder)
      finder.definitions
    end

    private

    def touched_in(path)
      definitions = self.class.definitions(File.read(File.join(@root, path)), path)
      definitions.select { |definition| @hunks[path].any? { |hunk| touches?(definition.lines, hunk) } }
    end

    def touches?(lines, (start, count))
      return start >= lines.begin && start < lines.end if count.zero?

      start <= lines.end && start + count - 1 >= lines.begin
    end
  end
end
