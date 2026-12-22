# frozen_string_literal: true

require "rails_helper"

# What the pages that list projects as picture cards show: which projects, in what order, each one's address,
# author, likes and date, and where their menus and page links lead.
RSpec.describe "Project card pages", type: :request do
  let(:viewer) { create(:user, :regular_user) }
  let(:owner) { create(:user, :regular_user, username: "cardowner") }

  around { |example| travel_to(Time.zone.local(2026, 11, 14, 12)) { example.run } }

  before { post login_authentication_path, params: { username_email: viewer.username, password: "asa32A353#" } }

  def doc = Nokogiri::HTML(response.body)

  def tiles = doc.css("#repositories-container .repository-container, #repositories-container .card")

  def title_link(tile) = tile.css("a").find { |a| a["href"].start_with?("/#{owner.username}/") && a.text.present? }

  def shown(tile)
    { title: title_link(tile).text.squish, href: title_link(tile)["href"],
      author: tile.at_css("a[href='/#{owner.username}']").text.squish,
      likes: tile.at_css(".likes, .text-danger small, .card-footer .text-primary").text[/\d+/] }
  end

  def project!(title, days_ago:, likes:, **attrs)
    create(:repository, owner: owner, users: [owner], title: title, **attrs).tap do |repo|
      repo.update_columns(created_at: days_ago.days.ago, like: likes)
      Category.create!(repository: repo, name: "Wearable")
      Equipment.create!(repository: repo, name: "Laser Cutter")
      Like.create!(user: viewer, repository: repo)
    end
  end

  def menu_hrefs(menu) = menu.css("a.dropdown-item, ul.filter a").map { |a| a["href"] }

  describe "the lists" do
    let!(:older) { project!("Older Lamp", days_ago: 3, likes: 7) }
    let!(:newer) { project!("Newer Box", days_ago: 2, likes: 0) }

    def expected(repo, likes, address = repo.slug)
      { title: repo.title, href: "/#{owner.username}/#{address}", author: owner.username, likes: likes }
    end

    it "shows a category's projects, newest first" do
      get category_path(slug: "wearable")

      expect(tiles.map { |tile| shown(tile) }).to eq([expected(newer, "0"), expected(older, "7")])
      expect(tiles.map { |tile| tile.text.squish }).to match([include("2 days ago"), include("3 days ago")])
    end

    it "shows an equipment's projects, newest first" do
      get equipment_path(slug: "laser-cutter")

      expect(tiles.map { |tile| shown(tile) }).to eq([expected(newer, "0"), expected(older, "7")])
      expect(tiles.map { |tile| tile.text.squish }).to match([include("2 days ago"), include("3 days ago")])
    end

    it "shows the liked projects, newest first, each at its id address" do
      get likes_user_path(viewer.username)

      expect(tiles.map { |tile| shown(tile) })
        .to eq([expected(newer, "0", newer.id), expected(older, "7", older.id)])
      expect(tiles.map { |tile| tile.text.squish }).to match([include("2 days ago"), include("3 days ago")])
    end

    it "marks a featured project on the category page only" do
      older.update_columns(featured: true)

      get category_path(slug: "wearable")

      expect(tiles.map { |tile| tile.css(".fa-star").size }).to eq([0, 1])
    end

    it "lists a project that has no description on the category page" do
      newer.update_columns(description: nil)

      get category_path(slug: "wearable")

      expect(tiles.map { |tile| title_link(tile).text.squish }).to eq(["Newer Box", "Older Lamp"])
    end

    it "shows on an Explore card the description up to its first break, the likes and the date" do
      older.update_columns(description: "Warm <b>light</b><br>second line")

      get explore_path(sort: "most_likes")

      card = doc.at_css(".card")
      expect(card.text.squish).to include("Older Lamp", "Warm light", "by cardowner", "7", "11 Nov 2026")
      expect(card.text).not_to include("second line")
      expect(card.at_css("[title='November 11, 2026']").text).to eq("11 Nov 2026")
    end
  end

  describe "the menus" do
    it "offers the category page's sorts for that category" do
      get category_path(slug: "wearable", sort: "most_likes")

      expect(menu_hrefs(doc.at_css("#repositories-index")))
        .to eq(%w[newest most_likes most_makes recently_updated].map { |sort| "/category/wearable?sort=#{sort}" })
    end

    it "offers the equipment page's sorts for that equipment" do
      get equipment_path(slug: "laser-cutter", sort: "most_likes")

      expect(menu_hrefs(doc.at_css("#repositories-index")))
        .to eq(%w[newest most_likes most_makes recently_updated].map { |sort| "/equipment/laser-cutter?sort=#{sort}" })
    end

    it "keeps the chosen category in the liked page's sort links" do
      get likes_user_path(viewer.username, category: "wearable")

      hrefs = doc.css("#sort-dropdown-menu + ul a").map { |a| a["href"] }
      expect(hrefs).to eq(%w[newest most_likes most_makes recently_updated].map do |sort|
        "/#{viewer.username}/likes?category=wearable&sort=#{sort}"
      end)
    end

    it "leads from the liked page's category menu to each category and back to all" do
      get likes_user_path(viewer.username)

      hrefs = doc.css("#category-dropdown-menu + ul a").map { |a| a["href"] }
      expect(hrefs.first).to eq("/#{viewer.username}/likes")
      expect(hrefs).to include("/#{viewer.username}/likes?category=wearable",
                               "/#{viewer.username}/likes?category=gng2101%2Fgng2501")
    end
  end

  describe "page links" do
    before { 13.times { |i| project!("Project #{i}", days_ago: i + 1, likes: 0) } }

    it "keep the sort and the category on the liked page" do
      get likes_user_path(viewer.username, category: "wearable", sort: "most_likes")

      second = doc.css("ul.pagination a").find { |a| a.text.strip == "2" }["href"]
      expect(Rack::Utils.parse_query(URI(second).query))
        .to eq("category" => "wearable", "sort" => "most_likes", "page" => "2")
    end
  end
end
