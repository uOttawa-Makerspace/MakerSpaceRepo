# frozen_string_literal: true

require "rails_helper"

# What spec/support/form_crawl_reads.rb records as left out.
RSpec.describe FormCrawl::Reads do
  %i[expect permit].each do |call|
    it "records a nested field that #{call} leaves out" do
      params = ActionController::Parameters.new(place: { name: "Desk", nmae: "Desk" })

      reads = described_class.record { params.public_send(call, place: [:name]) }

      expect([reads.dropped?(%w[place nmae]), reads.used?(%w[place name])]).to eq([true, true])
    end
  end
end
