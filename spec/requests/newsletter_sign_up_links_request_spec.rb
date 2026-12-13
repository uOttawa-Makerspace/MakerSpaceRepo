# frozen_string_literal: true

require "rails_helper"

# The home page card and the footer link to the sign-up form of the page's language.
RSpec.describe "Newsletter sign-up links", type: :request do
  before { block_external_http! }

  {
    "en" => "https://app.cyberimpact.com/clients/62473/subscribe-forms/EC742C89-FDF5-4113-837C-99F2918CA2F1",
    "fr" => "https://app.cyberimpact.com/clients/62473/subscribe-forms/9C8921D9-5B47-428A-8FB3-11315FFD0087"
  }.each do |locale, url|
    it "points the home page card and the footer at the #{locale} form" do
      get root_path(locale: locale)

      page = Nokogiri::HTML(response.body)
      hrefs = page.css("a[href*='cyberimpact'], a[href*='campaigner']").map { |a| a["href"] }
      expect(hrefs).to eq([url, url])
    end
  end
end
