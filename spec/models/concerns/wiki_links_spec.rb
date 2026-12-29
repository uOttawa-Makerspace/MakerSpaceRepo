# frozen_string_literal: true

require "rails_helper"

# The wiki pages linked in a description, which the learning module and proficient project pages show embedded.
RSpec.describe "Wiki links", mutant_expression: "WikiLinks*" do
  [LearningModule, ProficientProject].each do |model|
    describe model.name do
      def links(description) = described_model.new(description: description).extract_valid_urls

      define_method(:described_model) { model }

      it "lists the wiki pages of the description once each, in order" do
        text = "See https://wiki.makerepo.com/a and https://en.wiki.makerepo.com/b or https://wiki.makerepo.com/a again"
        expect(links(text)).to eq(["https://wiki.makerepo.com/a", "https://en.wiki.makerepo.com/b"])
        expect(links("http://wiki.makerepo.com/old")).to eq(["http://wiki.makerepo.com/old"])
      end

      it "leaves out other sites and addresses that are not web pages" do
        others = %w[https://example.org/ https://notwiki.makerepo.com/ https://wiki.makerepo.com.example.org/]
        expect(links(others.join(" "))).to eq([])
        expect(links("ftp://wiki.makerepo.com/a mailto:someone@wiki.makerepo.com")).to eq([])
      end

      it "keeps the good links of a description that also has an incomplete address" do
        ["write mailto: soon, or see", "http://[bad"].each do |start|
          expect(links("#{start} https://wiki.makerepo.com/a")).to eq(["https://wiki.makerepo.com/a"]), start
        end
      end

      it "has no links without a description" do
        expect(links(nil)).to eq([])
        expect(links("")).to eq([])
      end
    end
  end
end
