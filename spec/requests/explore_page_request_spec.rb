# frozen_string_literal: true

require "rails_helper"

# The filters, heading and results line of the explore and search pages.
RSpec.describe "Explore page", type: :request, mutant_expression: "SearchController*" do
  let(:user) { create(:user, :regular_user) }

  def doc
    Nokogiri::HTML(response.body)
  end

  def chosen
    doc.css("fieldset input[checked]").map { |input| input["id"] }
  end

  describe "the filters" do
    it "keeps the sort, the liked filter and the categories of a search chosen, and sends them with the search form" do
      post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }

      get search_path(q: "lamp", sort: "most_likes", liked: "1", category: %w[wearable gng2101/gng2501])

      expect(chosen).to eq(%w[sort_most_likes liked category_gng2101/gng2501 category_wearable])
      expect(doc.css("fieldset input").map { |input| input["form"] }.uniq).to eq(["SearchForm"])
      expect(doc.css("fieldset > legend").map { |legend| legend.text.strip }).to eq(["Sort by", "Filter by"])
    end
  end

  describe "what the search form sends" do
    # Every control the form holds or claims, as [name, value], in page order.
    def controls
      doc.css("#SearchForm input, input[form='SearchForm']").map { |input| [input["name"], input["value"]] }
    end

    it "offers each sort and category filter under the same name and value, once, in a GET to the search page" do
      get explore_path

      form = doc.at_css("form#SearchForm")
      expect([form["method"], URI(form["action"]).path]).to eq(["get", search_path])
      # "Newest" is ticked although nobody chose it, so it sends no sort.
      sorts = ["", "most_likes", "most_makes", "recently_updated"].map { |sort| ["sort", sort] }
      filters = Category::FILTERS.map { |slug| ["category[]", slug] }
      expect(controls).to eq([["q", nil], [nil, "Search"], *sorts, *filters])
    end

    it "offers relevance with a search text and the liked filter to a signed-in user" do
      post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }

      get search_path(q: "lamp")

      expect(controls.slice(2, 6))
        .to eq([%w[sort relevance], %w[sort newest], %w[sort most_likes], %w[sort most_makes],
                %w[sort recently_updated], %w[liked 1]])
    end
  end

  describe "the button that opens the filters on a phone" do
    def button
      doc.at_css("button#explore-filters-toggle")
    end

    def sign_in
      post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
    end

    it "says it is closed and names the one copy of both panels" do
      get explore_path

      expect(button.to_h).to include("type" => "button", "aria-expanded" => "false",
                                     "aria-controls" => "explore-filters", "data-bs-toggle" => "collapse",
                                     "data-bs-target" => "#explore-filters")
      expect(doc.css("#explore-filters").size).to eq(1)
      expect(doc.css("fieldset").size).to eq(2)
      expect(doc.css("#explore-filters fieldset").size).to eq(2)
    end

    it "counts no filter when only a sort is chosen" do
      get search_path(sort: "most_likes")
      expect(button.text.squish).to eq("Sort and filter")

      get search_path(sort: "most_likes", locale: "fr")
      expect(button.text.squish).to eq("Trier et filtrer")
    end

    it "counts one category, given as a list or as one value" do
      [%w[wearable], "wearable"].each do |category|
        get explore_path(category:, locale: "en")
        expect(button.text.squish).to eq("Sort and filter (1 filter on)")

        get explore_path(category:, locale: "fr")
        expect(button.text.squish).to eq("Trier et filtrer (1 filtre actif)")
      end
    end

    it "counts the liked filter and each category of a signed-in user's search" do
      sign_in

      get search_path(liked: "1", category: %w[wearable health-sciences])
      expect(button.text.squish).to eq("Sort and filter (3 filters on)")

      get search_path(liked: "1", category: %w[wearable health-sciences], locale: "fr")
      expect(button.text.squish).to eq("Trier et filtrer (3 filtres actifs)")
    end

    it "neither ticks nor counts the liked filter on the explore page, which does not apply it" do
      sign_in

      get explore_path(liked: "1", locale: "en")

      expect(button.text.squish).to eq("Sort and filter")
      expect(chosen).to eq(%w[sort_newest])
    end

    it "ticks and counts a category written the way the filter reads it, whatever its case or spaces" do
      get explore_path(category: ["Wearable", "virtual reality"], locale: "en")

      expect(chosen).to eq(%w[sort_newest category_wearable category_virtual-reality])
      expect(button.text.squish).to eq("Sort and filter (2 filters on)")
    end

    it "ticks and counts nothing for a category that only contains the name of one" do
      get explore_path(category: "wearable-things", locale: "en")

      expect(chosen).to eq(%w[sort_newest])
      expect(button.text.squish).to eq("Sort and filter")
    end

    it "ticks and counts nothing for categories sent as a hash, which match no project" do
      get explore_path(category: { wearable: "1" }, locale: "en")

      expect(chosen).to eq(%w[sort_newest])
      expect(button.text.squish).to eq("Sort and filter")
    end

    it "does not count a visitor's liked parameter or a category the page does not offer" do
      get search_path(liked: "1", category: %w[no-such-category])

      expect(button.text.squish).to eq("Sort and filter")
    end
  end

  describe "the heading" do
    it "is the one the other project lists use" do
      get explore_path

      expect(doc.css("h1.display-4.text-primary").map { |h| h.text.strip }).to eq(["Explore recent repositories"])
    end
  end

  describe "the results line" do
    def line
      doc.at_css("small.text-body-secondary")&.text&.squish
    end

    it "counts the repositories of the page shown" do
      create_list(:repository, 13)

      get explore_path(page: 2)
      expect(line).to eq("Displaying 13 - 13 of 13 repositories")

      get explore_path(locale: "fr")
      expect(line).to eq("Affichage de 1 à 12 sur 13 dépôts")
    end

    it "says repository when a search finds one" do
      create(:repository, title: "Laser Lamp")

      get search_path(q: "Laser")
      expect(line).to eq("Displaying 1 - 1 of 1 repository")

      get search_path(q: "Laser", locale: "fr")
      expect(line).to eq("Affichage de 1 à 1 sur 1 dépôt")
    end

    it "is left out when nothing is found" do
      get search_path(q: "nothing at all")

      expect(line).to be_nil
    end
  end
end
