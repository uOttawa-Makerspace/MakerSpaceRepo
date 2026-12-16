# frozen_string_literal: true

require "rails_helper"

# The badge list (badges/_badge_list) is drawn by the badges page, its XHR fragment and the
# search: twenty badges a page, each with its earner's name and the training's badge icon, and
# the "Displaying badges" range above and below the list when there is at least one badge.
RSpec.describe "Badge list",
  type: :request,
  mutant_expression: ["BadgesController#index", "BadgesController#search"] do
  let(:skill) { create(:skill) }
  let(:training) { create(:training, name_en: "Laser EN", name_fr: "Laser FR", skill: skill, has_badge: true) }
  let(:session_record) { create(:training_session, training: training, level: "Intermediate") }
  let(:earner) { create(:user, :regular_user, name: "Ada Earner", username: "adaearner") }

  before { OrderStatus.find_by!(name: "In progress") }

  def certify(user, level: "Intermediate")
    create(:certification, user: user, training_session: session_record, training: training, level: level)
  end

  def cards
    Nokogiri::HTML(response.body).css(".col-md-3")
  end

  pages = {
    "the badges page" => -> { get badges_path },
    "the badges page fragment" => -> { get badges_path(format: :js), xhr: true },
    "the badge search" => -> { get search_badges_path(search: "laser") },
  }

  pages.each do |page, visit|
    describe page do
      it "shows each badge with its earner's profile link, its icon and the badge link" do
        cert = certify(earner)
        log_in!(earner)

        instance_exec(&visit)

        expect(response).to have_http_status(:ok)
        expect(cards.size).to eq(1)
        card = cards.first
        expect(card.at_css("a[href='/adaearner']").text).to eq("Ada Earner")
        expect(card.at_css("a[href='/badges/#{cert.share_token}'] svg title").text).to eq("Laser EN")
        expect(card.css("svg tspan").map { |line| line.text.strip }).to eq(["Laser EN", "II"])
        expect(response.body.scan("Displaying badges").size).to eq(2)
        expect(Nokogiri::HTML(response.body).text.squish).to include("Displaying badges 1 - 1 of 1 in total")
      end

      it "shows no badge and no range when there is no badge to show" do
        log_in!(earner)

        instance_exec(&visit)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Badges")
        expect(cards).to be_empty
        expect(response.body).not_to include("Displaying badges")
      end

      it "answers with a server error when a badge cannot be drawn instead of answering OK with an error notice" do
        certify(earner)
        log_in!(earner)
        allow(TrainingLevel).to receive(:numeral).and_raise(ArgumentError, "badge icon failed")

        instance_exec(&visit)

        expect(response).to have_http_status(:internal_server_error)
      end
    end
  end

  describe "pagination" do
    before do
      21.times { |i| certify(create(:user, :regular_user, name: "Earner #{i}")) }
      sign_in_as(:staff)
    end

    it "shows twenty badges on the first page with the range and a link to the second page" do
      get badges_path

      expect(cards.size).to eq(20)
      expect(Nokogiri::HTML(response.body).text.squish).to include("Displaying badges 1 - 20 of 21 in total")
      expect(Nokogiri::HTML(response.body).css("a[href*='page=2']")).to be_present
    end

    it "shows the last badge on the second page" do
      get badges_path(page: 2)

      expect(cards.size).to eq(1)
      expect(Nokogiri::HTML(response.body).text.squish).to include("Displaying badges 21 - 21 of 21 in total")
    end

    it "keeps the search term in the link to the next page of a search" do
      get search_badges_path(search: "laser")

      expect(cards.size).to eq(20)
      expect(Nokogiri::HTML(response.body).css("a[href*='page=2'][href*='search=laser']")).to be_present
    end
  end
end
