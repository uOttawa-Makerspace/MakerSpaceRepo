# frozen_string_literal: true

require "rails_helper"

# The filters and heading of the explore and search pages.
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
end
