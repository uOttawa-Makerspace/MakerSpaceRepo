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
