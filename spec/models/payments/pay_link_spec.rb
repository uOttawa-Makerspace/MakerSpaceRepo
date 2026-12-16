# frozen_string_literal: true

require "rails_helper"

RSpec.describe Payments::PayLink do
  describe ".https" do
    it "returns the address as an https URI" do
      uri = described_class.https("https://shop.example.test/invoices/abc?x=1")

      expect(uri).to be_a(URI::HTTPS)
      expect(uri.to_s).to eq("https://shop.example.test/invoices/abc?x=1")
    end

    it "refuses blank, non-https, host-less and unparseable values" do
      bad = [nil, "", "http://shop.example.test/a", "javascript:alert(1)", "/invoices/abc", "https://",
             "https://exa mple.test"]
      bad.each do |value|
        expect { described_class.https(value) }.to raise_error(described_class::Refused), "accepted #{value.inspect}"
      end
    end
  end
end
