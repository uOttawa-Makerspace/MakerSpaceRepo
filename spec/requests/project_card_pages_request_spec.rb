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

  def tiles = doc.css("#repositories-container .card")

  def title_link(tile) = tile.css("a").find { |a| a["href"].start_with?("/#{owner.username}/") && a.text.present? }

  def shown(tile)
    { title: title_link(tile).text.squish, href: title_link(tile)["href"],
      author: tile.at_css("a[href='/#{owner.username}']").text.squish,
      likes: tile.at_css(".card-footer .text-primary .visually-hidden").text }
  end

  def project!(title, days_ago:, likes:, **attrs)
    create(:repository, owner: owner, users: [owner], title: title, **attrs).tap do |repo|
      repo.update_columns(created_at: days_ago.days.ago, like: likes)
      Category.create!(repository: repo, name: "Wearable")
      Equipment.create!(repository: repo, name: "Laser Cutter")
      Like.create!(user: viewer, repository: repo)
    end
  end

  def menu_hrefs(menu) = menu.css("a.dropdown-item").map { |a| a["href"] }

  def current_links(menu_id)
    doc.css("##{menu_id} + ul a[aria-current='true'].active").map { |a| a.text.squish }
  end

  describe "the lists" do
    let!(:older) { project!("Older Lamp", days_ago: 3, likes: 7) }
    let!(:newer) { project!("Newer Box", days_ago: 2, likes: 0) }

    def expected(repo, likes)
      { title: repo.title, href: "/#{owner.username}/#{repo.slug}", author: owner.username, likes: likes }
    end

    it "shows a category's projects, newest first" do
      get category_path(slug: "wearable")

      expect(tiles.map { |tile| shown(tile) }).to eq([expected(newer, "0 likes"), expected(older, "7 likes")])
      expect(tiles.map { |tile| tile.text.squish }).to match([include("12 Nov 2026"), include("11 Nov 2026")])
    end

    it "shows an equipment's projects, newest first" do
      get equipment_path(slug: "laser-cutter")

      expect(tiles.map { |tile| shown(tile) }).to eq([expected(newer, "0 likes"), expected(older, "7 likes")])
      expect(tiles.map { |tile| tile.text.squish }).to match([include("12 Nov 2026"), include("11 Nov 2026")])
    end

    it "shows the liked projects, newest first, each at its usual address" do
      get likes_user_path(viewer.username)

      expect(tiles.map { |tile| shown(tile) })
        .to eq([expected(newer, "0 likes"), expected(older, "7 likes")])
      expect(tiles.map { |tile| tile.text.squish }).to match([include("12 Nov 2026"), include("11 Nov 2026")])
    end

    it "marks a featured project with a star, named for a screen reader, on the category, equipment and liked pages" do
      older.update_columns(featured: true)

      [category_path(slug: "wearable"),
       equipment_path(slug: "laser-cutter"),
       likes_user_path(viewer.username)].each do |path|
        get path

        expect(tiles.map { |tile| tile.css(".fa-star[aria-hidden='true'] + .visually-hidden").map(&:text) })
          .to eq([[], ["Featured"]]), path
      end
    end

    it "gives each card one link to its project on the category, equipment and liked pages" do
      [category_path(slug: "wearable"),
       equipment_path(slug: "laser-cutter"),
       likes_user_path(viewer.username)].each do |path|
        get path

        expect(tiles.map { |tile| tile.css("a").count { |a| a["href"].start_with?("/#{owner.username}/") } })
          .to eq([1, 1]), path
      end
    end

    it "lists a project that has no description on the category page" do
      newer.update_columns(description: nil)

      get category_path(slug: "wearable")

      expect(tiles.map { |tile| title_link(tile).text.squish }).to eq(["Newer Box", "Older Lamp"])
    end

    it "shows on an Explore card the description up to its first break, the likes and the date" do
      older.update_columns(description: "Warm <b>light</b><br>second line")

      get explore_path(sort: "most_likes")

      card = doc.at_css("section .card")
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

    it "leads from the liked page's category menu back to all, and to a category whose key holds a slash" do
      get likes_user_path(viewer.username)

      hrefs = doc.css("#category-dropdown-menu + ul a").map { |a| a["href"] }
      expect(hrefs.first).to eq("/#{viewer.username}/likes")
      expect(hrefs).to include("/#{viewer.username}/likes?category=gng2101%2Fgng2501")
    end
  end

  describe "the current link of each menu" do
    it "is the sort applied on the category and equipment pages" do
      [category_path(slug: "wearable", sort: "most_likes"),
       equipment_path(slug: "laser-cutter", sort: "most_likes")].each do |path|
        get path

        expect(current_links("sort-dropdown-menu").size).to eq(1), path
        expect(current_links("sort-dropdown-menu").first).to start_with("Most Likes")
        expect(doc.at_css("#sort-dropdown-menu").text.squish).to eq("Most Likes")
      end
    end

    it "is the newest on a page whose sort was not chosen or is not known" do
      [category_path(slug: "wearable"), equipment_path(slug: "laser-cutter", sort: ["x"])].each do |path|
        get path

        expect(response).to have_http_status(:ok), path
        expect(current_links("sort-dropdown-menu").first).to start_with("Newest")
        expect(doc.at_css("#sort-dropdown-menu").text.squish).to eq("Newest")
      end
    end

    it "is the chosen category and sort on the liked page" do
      get likes_user_path(viewer.username, category: "wearable", sort: "most_makes")

      expect(current_links("category-dropdown-menu")).to eq(["Wearable"])
      expect(current_links("sort-dropdown-menu")).to eq(["Most Makes"])
    end

    it "is every category on a liked page without one" do
      get likes_user_path(viewer.username)

      expect(current_links("category-dropdown-menu")).to eq(["All categories"])
    end
  end

  describe "the liked page's menus" do
    it "link to all and then to each category filter, in their order" do
      get likes_user_path(viewer.username)

      expect(doc.css("#category-dropdown-menu + ul a").map { |a| Rack::Utils.parse_query(URI(a["href"]).query) })
        .to eq([{}] + Category::FILTERS.map { |slug| { "category" => slug } })
      expect(doc.css("#category-dropdown-menu + ul a").map { |a| URI(a["href"]).path }.uniq)
        .to eq(["/#{viewer.username}/likes"])
    end

    it "keep the chosen sort when another category is picked" do
      get likes_user_path(viewer.username, sort: "most_likes")

      hrefs = doc.css("#category-dropdown-menu + ul a").map { |a| a["href"] }
      expect(hrefs.first).to eq("/#{viewer.username}/likes?sort=most_likes")
      expect(hrefs).to include("/#{viewer.username}/likes?category=wearable&sort=most_likes")
    end

    it "offer every category filter by its name" do
      get likes_user_path(viewer.username)

      expect(doc.css("#category-dropdown-menu + ul a").map { |a| a.text.squish })
        .to eq(["All categories", "Internet of Things", "Course-related Projects", "GNG2101/GNG2501", "GNG1103/GNG1503",
                "Health Sciences", "Wearable", "Mobile Development", "Virtual Reality", "Other Projects",
                "uOttawa Team Projects"])
    end

    it "are in French with the page" do
      get likes_user_path(viewer.username, locale: "fr")

      expect(doc.at_css("h1").text).to eq("Mes projets aimés")
      expect(doc.at_css("title").text).to include("Mes projets aimés")
      expect(doc.at_css("#category-dropdown-menu + ul a").text.squish).to eq("Toutes les catégories")
      expect(doc.at_css("#repositories-index").text).to include("Aucun projet aimé à afficher.")
      expect(doc.at_css("#repositories-index").text).not_to include("My Likes", "All categories", "All / Tous")
    end
  end

  describe "a list with a project, in French" do
    before { project!("Lampe", days_ago: 3, likes: 7).then { project!("Boîte", days_ago: 2, likes: 1) } }

    it "writes each card's date, its hint and its likes in French" do
      [category_path(slug: "wearable", locale: "fr"),
       equipment_path(slug: "laser-cutter", locale: "fr"),
       likes_user_path(viewer.username, locale: "fr")].each do |path|
        get path

        footers = tiles.map { |tile| tile.at_css(".card-footer") }
        expect(footers.map { |footer| footer.at_css(".text-primary .visually-hidden").text })
          .to eq(["1 mention J'aime", "7 mentions J'aime"]), path
        expect(footers.map { |footer| footer.css("[title]").last }.map { |date| [date.text, date["title"]] })
          .to eq([["12 nov. 2026", "12 novembre 2026"], ["11 nov. 2026", "11 novembre 2026"]]), path
        expect(footers.first.text.squish).to start_with("par cardowner")
      end
    end
  end

  describe "a sort that is not one of the sorts" do
    before do
      project!("Liked Less", days_ago: 1, likes: 0)
      project!("Liked More", days_ago: 2, likes: 9)
    end

    it "lists the newest first and marks Newest, on the category and the equipment page" do
      [category_path(slug: "wearable", sort: "bogus"),
       equipment_path(slug: "laser-cutter", sort: "bogus")].each do |path|
        get path

        expect(response).to have_http_status(:ok), path
        expect(tiles.map { |tile| title_link(tile).text }).to eq(["Liked Less", "Liked More"]), path
        expect(current_links("sort-dropdown-menu")).to eq(["Newest"]), path
        expect(doc.at_css("#sort-dropdown-menu").text.squish).to eq("Newest")
      end
    end
  end

  describe "an empty list" do
    {
      "a category" => [-> { category_path(slug: "wearable") }, "No projects to show yet."],
      "a category's featured projects" => [-> { category_path(slug: "wearable", featured: "yes") },
                                           "No projects to show yet."],
      "an equipment" => [-> { equipment_path(slug: "laser-cutter") }, "No projects to show yet."],
      "the liked projects" => [-> { likes_user_path(viewer.username) }, "No liked projects to show."]
    }.each do |name, (path, sentence)|
      it "says so for #{name}" do
        get instance_exec(&path)

        expect(doc.at_css("#repositories-container p").text).to eq(sentence)
        expect(tiles).to be_empty
      end
    end

    it "is not said once something is listed" do
      project!("Only Lamp", days_ago: 1, likes: 0)

      get category_path(slug: "wearable")

      expect(doc.at_css("#repositories-container").text).not_to include("No projects to show")
    end
  end

  describe "the joined projects tab" do
    it "shows each joined proposal as a card with one link, its author and the day it was added" do
      author = create(:user, :regular_user, username: "teammate")
      proposal = create(:project_proposal, user: author, title: "Bike rack")
      proposal.update_columns(created_at: 4.days.ago)
      ProjectJoin.create!(user: viewer, project_proposal: proposal)

      get user_path(viewer.username, show: "projects_assigned")

      card = doc.at_css(".card")
      expect(card.css("a").map { |a| [a.text.squish, a["href"]] })
        .to eq([["Bike rack", project_proposal_path(proposal)], ["teammate", user_path("teammate")]])
      expect(card.css("h2.media-card-title a").size).to eq(1)
      expect(card.text.squish).to include("by teammate", "10 Nov 2026")
      expect(card.at_css("[title='November 10, 2026']").text).to eq("10 Nov 2026")
    end
  end

  describe "a joined proposal whose author deleted their account" do
    it "has its card, with the deleted-user label and no name or profile link" do
      author = create(:user, :regular_user, username: "goneauthor")
      proposal = create(:project_proposal, user: author, title: "Orphaned rack", username: "goneauthor")
      ProjectJoin.create!(user: viewer, project_proposal: proposal)
      author.update_columns(deleted: true)

      get user_path(viewer.username, show: "projects_assigned")

      expect(response).to have_http_status(:ok)
      card = doc.at_css(".card")
      expect(card.at_css(".card-footer").text.squish).to start_with("by [Deleted User]")
      expect(card.css("a").map { |a| a["href"] }).to eq([project_proposal_path(proposal)])
      expect(card.text).not_to include("goneauthor")
    end
  end

  describe "the count above the joined projects tab" do
    before do
      3.times { |i| project!("Own #{i}", days_ago: i + 1, likes: 0).update!(owner: viewer, users: [viewer]) }
      2.times { ProjectJoin.create!(user: viewer, project_proposal: create(:project_proposal)) }
    end

    { "en" => "Displaying 1 - 2 of 2 joined projects", "fr" => "Affichage de 1 à 2 sur 2 projets participés" }
      .each do |locale, line|
        it "counts the joined projects, not the repositories, in #{locale}" do
          get user_path(viewer.username, show: "projects_assigned", locale: locale)

          expect(doc.css(".card").size).to eq(2)
          expect(doc.at_css("section.mb-3 small").text.squish).to eq(line)
          expect(doc.css("section.mb-3 ul.pagination")).to be_empty
        end
      end
  end

  describe "the order of the joined projects tab" do
    it "is the order the projects were joined in, however the rows are stored" do
      joins = %w[First Second Third].map do |title|
        ProjectJoin.create!(user: viewer, project_proposal: create(:project_proposal, user: viewer, title: title))
      end
      # An updated row is stored after the others, so a read without an order returns it last.
      joins.first.touch

      get user_path(viewer.username, show: "projects_assigned")

      expect(doc.css(".media-card-title").map { |title| title.text.squish }).to eq(%w[First Second Third])
    end
  end

  describe "the box around a list" do
    it "is the list's own container alone on the category, equipment and liked pages" do
      [category_path(slug: "wearable"),
       equipment_path(slug: "laser-cutter"),
       likes_user_path(viewer.username)].each do |path|
        get path

        expect(doc.at_css("main#main-content")["class"].split).not_to include("container-lg"), path
        expect(doc.at_css("main#main-content #repositories-index")["class"].split).to include("container"), path
      end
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
