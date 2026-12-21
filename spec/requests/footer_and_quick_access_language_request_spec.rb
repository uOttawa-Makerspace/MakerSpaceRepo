# frozen_string_literal: true

require "rails_helper"

# The shared footer and the admin quick access bar are drawn in the page's language. The two brand taglines
# stay as they are in both languages: each names its own logo, CGEC in French and CEED in English.
RSpec.describe "Footer and quick access bar language", type: :request do
  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin) }

  before { block_external_http! }

  def page
    Nokogiri::HTML(response.body)
  end

  def footer
    page.at_css("footer")
  end

  def quick_access_bar
    page.at_css("#quick-access-bar").text.squish
  end

  def login!(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
  end

  describe "footer" do
    it "is in English on an English page" do
      get contact_path(locale: "en")

      expect(response).to have_http_status(:ok)
      expect(footer.css(".brand-tagline").map(&:text)).to eq(["ALIMENTÉ PAR", "POWERED BY"])
      expect(footer.css("img").map { |img| img["alt"] }).to eq(["CGEC Logo", "CEED Logo"])
      expect(footer.at_css("a[href*='campus-maps/stem-complex']").text).to eq("STEM Building, uOttawa")
      expect(footer.at_css("a[href='mailto:ceed@uottawa.ca']").text).to eq("ceed@uottawa.ca")
    end

    it "is in French on a French page" do
      get contact_path(locale: "fr")

      expect(response).to have_http_status(:ok)
      expect(footer.css(".brand-tagline").map(&:text)).to eq(["ALIMENTÉ PAR", "POWERED BY"])
      expect(footer.css("img").map { |img| img["alt"] }).to eq(["Logo du CGEC", "Logo du CEED"])
      expect(footer.at_css("a[href*='campus-maps/stem-complex']").text).to eq("Complexe STEM, uOttawa")
      expect(footer.at_css("a[href='mailto:ceed@uottawa.ca']").text).to eq("ceed@uottawa.ca")
    end
  end

  describe "quick access bar" do
    before { login!(admin) }

    labels = { "en" => ["Pin Page", "Unpin Page"], "fr" => ["Épingler la page", "Désépingler la page"] }
    labels.each do |locale, (pin, unpin)|
      it "offers to pin a page in #{locale}" do
        get contact_path(locale: locale)

        expect(response).to have_http_status(:ok)
        expect(quick_access_bar).to include(pin)
        expect(quick_access_bar).not_to include(unpin)
      end

      it "offers to unpin a pinned page in #{locale}" do
        QuickAccessLink.create!(user: admin, name: "Contact", path: contact_path)
        get contact_path(locale: locale)

        expect(response).to have_http_status(:ok)
        expect(quick_access_bar).to include(unpin)
      end
    end
  end
end
