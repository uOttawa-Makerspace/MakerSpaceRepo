# frozen_string_literal: true

require "rails_helper"

RSpec.describe FilteredNames do
  describe ".patterns" do
    it "finds each name as a part of a longer one, in any case, as the request log does" do
      names = described_class::PARTS.flat_map { |part| ["x_#{part}_x", "X_#{part.upcase}_X"] }
      missed = names.reject { |name| described_class.patterns.any? { |pattern| pattern.match?(name) } }

      expect(missed).to be_empty
    end

    it "lets every other name through" do
      %w[username request_id reference].each do |name|
        expect(described_class.patterns.none? { |pattern| pattern.match?(name) }).to be(true), name
      end
    end

    it "gives nothing but patterns, the request log's own among them" do
      expect(described_class.patterns).to all(be_a(Regexp))
      expect(described_class.patterns).to include(*described_class::PATTERNS)
    end
  end
end
