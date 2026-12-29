# frozen_string_literal: true

require "rails_helper"

# The page of earned badges reads its wording from the locale files, in the reader's language.
RSpec.describe "Earned badges page by language", type: :request, mutant_expression: "BadgesController#index" do
  include ContentSpecHelpers

  let(:member) { create(:user, :regular_user, name: "Maxine Membre") }
  let(:training) { create(:training, name_en: "Laser cutting", name_fr: "Découpe laser", has_badge: true) }

  def earn_badge
    session = create(:training_session, training: training)
    create(:certification, user: member, training: training, training_session: session)
  end

  def main = Nokogiri::HTML(response.body).at_css("main")

  def heading = main.at_css("h2").text.squish

  def search_placeholder = main.at_css("#search_bar")["placeholder"]

  it "keeps the English wording" do
    earn_badge
    content_login!(member)
    get badges_path

    expect(heading).to eq("Badges")
    expect(search_placeholder).to eq("Search by Badge Name, User, Description ...")
    expect(main.css("svg title").map(&:text)).to eq(["Laser cutting"])
  end

  %i[member staff admin].each do |role|
    it "shows a #{role} the list, filled or empty, in French" do
      content_login!(role == :member ? member : create(:user, role))

      get badges_path, params: { locale: "fr" }
      expect(search_placeholder).to eq("Rechercher un badge ou un membre...")
      expect(main.css("svg")).to be_empty

      earn_badge
      get badges_path, params: { locale: "fr" }
      expect(heading).to eq("Badges")
      expect(main.css("svg title").map(&:text)).to eq(["Découpe laser"])
      expect(main.text).not_to include("Search", "Laser cutting")
    end
  end
end
