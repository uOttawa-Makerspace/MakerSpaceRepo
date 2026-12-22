# frozen_string_literal: true

require "rails_helper"

# Chunk 17: SearchController (explore, search, category, equipment) as seen by
# a guest. All actions are public. Repository.public_repos limits explore and
# search to share_type "public"; the owner's username is the only user data in
# a result card.
RSpec.describe "Search and explore", type: :request, mutant_expression: "SearchController*" do
  let!(:pub_laser) { create(:repository, title: "Laser Cut Lamp", description: "A lamp") }
  let!(:pub_robot) { create(:repository, title: "Robot Arm", description: "Servo driven") }
  let!(:private_laser) { create(:repository, :private, title: "Laser Secret Prototype", description: "Hidden") }

  def repos
    controller.instance_variable_get(:@repositories).to_a
  end

  describe "GET /explore", mutant_expression: "SearchController#explore" do
    it "lists public repositories newest first and never private ones" do
      get explore_path
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([pub_robot, pub_laser])
      expect(response.body).to include("Laser Cut Lamp")
      expect(response.body).not_to include("Laser Secret Prototype")
    end

    it "shows the card of a project stored without a description, by its title" do
      pub_robot.update_columns(description: nil)
      get explore_path
      expect(response).to have_http_status(:ok)
      cards = Capybara.string(response.body)
      expect(cards).to have_css(".card .card-body", text: /\ARobot Arm\z/, normalize_ws: true)
      expect(cards).to have_css(".card .card-body", text: "Laser Cut Lamp A lamp", normalize_ws: true)
    end

    it "paginates by 12" do
      create_list(:repository, 12)
      get explore_path
      expect(repos.size).to eq(12)
      get explore_path(page: 2)
      expect(repos.size).to eq(2)
    end

    it "answers 200 with an empty page past the end" do
      get explore_path(page: 99)
      expect(response).to have_http_status(:ok)
    end

    it "filters by category slug and ignores unknown slugs" do
      CategoryOption.find_or_create_by!(name: "Wearable")
      Category.create!(repository_id: pub_robot.id, name: "Wearable")
      get explore_path(category: "wearable")
      expect(repos).to eq([pub_robot])
    end

    it "lists nothing for an unknown category slug" do
      get explore_path(category: "nonsense")
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([])
    end

    it "lists nothing for a category param that is not a slug string" do
      get "/explore?category[a]=wearable"
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([])
    end

    it "sorts by most_likes and ignores a hostile sort value" do
      pub_laser.update_columns(like: 5)
      get explore_path(sort: "most_likes")
      expect(repos.first).to eq(pub_laser)
      get explore_path(sort: "created_at; DROP TABLE repositories")
      expect(response).to have_http_status(:ok)
      expect(Repository.count).to eq(3)
    end
  end

  describe "GET /search", mutant_expression: "SearchController#search" do
    it "matches by fuzzy title and renders the explore view" do
      get search_path(q: "Laser")
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([pub_laser])
      expect(response.body).to include("Search results for Laser")
    end

    it "matches the description too" do
      get search_path(q: "Servo driven")
      expect(repos).to include(pub_robot)
    end

    # What a guest can learn about private repos: nothing (title, description or existence).
    it "never returns or leaks private repositories, by title or description" do
      get search_path(q: "Laser Secret Prototype")
      expect(repos).not_to include(private_laser)
      expect(response.body).not_to include("Hidden")
      get search_path(q: "Hidden")
      expect(repos).to be_empty
    end

    it "returns every public repository for an empty query" do
      get search_path(q: "")
      expect(response).to have_http_status(:ok)
      expect(repos).to match_array([pub_laser, pub_robot])
      get search_path
      expect(repos).to match_array([pub_laser, pub_robot])
    end

    it "returns nothing (200) for a query that matches nothing" do
      get search_path(q: "zzzzqqqq")
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([])
    end

    it "treats SQL metacharacters and LIKE wildcards as plain text" do
      ["'; DROP TABLE repositories; --", "%", "_", "\\", "\" OR 1=1 --", "a" * 5000].each do |q|
        get search_path(q: q)
        expect(response).to have_http_status(:ok), q[0, 30].inspect
      end
      expect(Repository.count).to eq(3)
    end

    it "escapes markup in the echoed query (heading and title)" do
      get search_path(q: "<script>alert(1)</script>")
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<script>alert(1)</script>")
      expect(response.body).to include("&lt;script&gt;alert(1)&lt;/script&gt;")
    end

    it "drops NUL bytes from the query and searches for the rest" do
      get search_path(q: "Las\u0000er")
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([pub_laser])
    end

    it "treats an array or hash q param as no query" do
      get "/search?q[]=Laser"
      expect(response).to have_http_status(:ok)
      expect(repos).to match_array([pub_laser, pub_robot])
      get "/search?q[a]=Laser"
      expect(response).to have_http_status(:ok)
      expect(repos).to match_array([pub_laser, pub_robot])
      expect(response.body).not_to include("Search results for")
    end

    it "lists nothing when no category slug is known, and ignores unknown ones next to known ones" do
      CategoryOption.find_or_create_by!(name: "Wearable")
      Category.create!(repository_id: pub_robot.id, name: "Wearable")
      get "/search?category[]=nonsense"
      expect(repos).to eq([])
      get "/search?category=nonsense"
      expect(repos).to eq([])
      get "/search?category[a]=wearable"
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([])
      get "/search?category[]=nonsense&category[]=wearable"
      expect(repos).to eq([pub_robot])
    end

    it "filters by multiple categories" do
      CategoryOption.find_or_create_by!(name: "Wearable")
      CategoryOption.find_or_create_by!(name: "Virtual Reality")
      Category.create!(repository_id: pub_robot.id, name: "Wearable")
      Category.create!(repository_id: pub_laser.id, name: "Virtual Reality")
      get "/search?category[]=wearable&category[]=virtual-reality"
      expect(repos).to match_array([pub_robot, pub_laser])
      get "/search?category=wearable"
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([pub_robot])
    end

    it "combines a query with the category filter" do
      CategoryOption.find_or_create_by!(name: "Wearable")
      worn = create(:repository, title: "Laser Etched Bracelet", description: "Worn on the wrist")
      Category.create!(repository_id: worn.id, name: "Wearable")

      get search_path(q: "Laser", category: "wearable")

      expect(response).to have_http_status(:ok)
      expect(repos).to eq([worn])
    end

    it "combines a query with the liked filter for a signed-in user" do
      liked = create(:repository, title: "Laser Etched Bracelet", description: "Worn on the wrist")
      user = sign_in_as(:regular)
      Like.create!(user_id: user.id, repository_id: liked.id)

      get search_path(q: "Laser", liked: "1")

      expect(response).to have_http_status(:ok)
      expect(repos).to eq([liked])
    end

    it "finds a word of a long description, and French and English forms of a word" do
      description = "A small box for the garden. It reads the wind, the rain and the light every minute, logs " \
                    "them to a memory card and draws a chart on a screen by the door. It runs on an Arduino."
      weather = create(:repository, title: "Weather Box", description:)
      printer = create(:repository, title: "Imprimante du labo", description: "Imprimantes partagées")

      get search_path(q: "arduino")
      expect(repos).to eq([weather])

      get search_path(q: "imprimantes")
      expect(repos).to eq([printer])
    end

    it "lists the repositories with every word first, then those with any of them" do
      both = create(:repository, title: "Découpe laser du bois", description: "Atelier")
      english = create(:repository, title: "Laser engraving", description: "Wood")

      get search_path(q: "découpe laser")

      expect(repos.first).to eq(both)
      expect(repos).to contain_exactly(both, english, pub_laser)
    end

    it "orders a query with a category filter by the chosen sort, or by relevance when none is chosen" do
      CategoryOption.find_or_create_by!(name: "Wearable")
      plain = create(:repository, title: "Lamp", description: "A desk lamp")
      kit = create(:repository, title: "Lamp Stand Kit", description: "A lamp stand")
      create(:repository, title: "Lamp Shade", description: "Not filed")
      [plain, kit].each { |repo| Category.create!(repository_id: repo.id, name: "Wearable") }
      plain.update!(like: 1)
      kit.update!(like: 7)

      get search_path(q: "Lamp", sort: "most_likes", category: "wearable")
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([kit, plain])

      get search_path(q: "Lamp", category: "wearable")
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([plain, kit])
    end

    it "answers a very long query" do
      get search_path(q: (["Laser"] * 3000).join(" "))

      expect(response).to have_http_status(:ok)
      expect(repos).to eq([pub_laser])
    end

    it "matches without regard to accents, in the query or in the title" do
      accented = create(:repository, title: "Découpe Bois", description: "Planche")
      plain = create(:repository, title: "Decoupe Carton", description: "Boite")

      get search_path(q: "decoupe")
      expect(repos).to contain_exactly(accented, plain)

      get search_path(q: "découpe")
      expect(repos).to contain_exactly(accented, plain)
    end

    it "counts every match for the pager and pages them by 12" do
      13.times { |n| create(:repository, title: "Zeppelin Model #{n}", description: "Airship") }

      get search_path(q: "Zeppelin")
      expect(controller.instance_variable_get(:@pagy).count).to eq(13)
      expect(repos.size).to eq(12)

      get search_path(q: "Zeppelin", page: 2)
      expect(repos.size).to eq(1)
      expect(repos.map(&:title)).to all(start_with("Zeppelin Model"))
    end

    it "ignores the liked filter for a guest and applies it for a signed-in user" do
      get search_path(liked: "1")
      expect(repos).to match_array([pub_laser, pub_robot])
      user = sign_in_as(:regular)
      Like.create!(user_id: user.id, repository_id: pub_robot.id)
      get search_path(liked: "1")
      expect(repos).to eq([pub_robot])
    end
  end

  describe "GET /category/:slug and /equipment/:slug",
    mutant_expression: ["SearchController#category", "SearchController#equipment"] do
    # both pages go through Repository.public_repos, like explore and search
    it "lists only public repos filed under a legacy category, never private ones" do
      pub_robot.update_columns(category: "Mobile")
      private_laser.update_columns(category: "Mobile")
      get category_path(slug: "mobile-development")
      expect(response).to have_http_status(:ok)
      expect(repos.map(&:title)).to eq(["Robot Arm"])
      expect(response.body).not_to include("Laser Secret Prototype")
      expect(session[:user_id]).to be_nil
    end

    it "lists only public repos filed under a new-style category, for a guest and a signed-in user" do
      CategoryOption.find_or_create_by!(name: "Wearable")
      Category.create!(repository_id: private_laser.id, name: "Wearable")
      Category.create!(repository_id: pub_robot.id, name: "Wearable")
      get category_path(slug: "wearable")
      expect(repos).to eq([pub_robot])
      sign_in_as(:regular)
      get category_path(slug: "wearable")
      expect(repos).to eq([pub_robot])
    end

    it "a private repo's own owner and admin do not see it on the public category page either" do
      CategoryOption.find_or_create_by!(name: "Wearable")
      Category.create!(repository_id: private_laser.id, name: "Wearable")
      sign_in_as(:admin)
      get category_path(slug: "wearable")
      expect(repos).to be_empty
    end

    it "joins the legacy column, the category name and the category option link, listing each repo once" do
      wearable = CategoryOption.find_or_create_by!(name: "Wearable")
      third = create(:repository, title: "Glove Synth")
      pub_robot.update_columns(category: "Wearables")
      Category.create!(repository_id: pub_robot.id, name: "Wearable")
      Category.create!(repository_id: pub_laser.id, name: "Renamed option", category_option_id: wearable.id)
      Category.create!(repository_id: third.id, name: "Wearable", category_option_id: wearable.id)
      Category.create!(repository_id: private_laser.id, name: "Renamed option", category_option_id: wearable.id)
      pub_robot.update_columns(created_at: 3.days.ago)
      pub_laser.update_columns(created_at: 2.days.ago)
      third.update_columns(created_at: 1.day.ago)

      get category_path(slug: "wearable")

      expect(repos).to eq([third, pub_laser, pub_robot])
    end

    it "sorts a category page by the sort param" do
      pub_robot.update_columns(category: "Mobile", like: 1)
      pub_laser.update_columns(category: "Mobile", like: 7)

      get category_path(slug: "mobile-development", sort: "most_likes")

      expect(repos).to eq([pub_laser, pub_robot])
    end

    it "lists only featured repos, most recently updated first, when featured is asked for" do
      third = create(:repository, title: "Glove Synth")
      [pub_robot, pub_laser, third].each { |repo| repo.update_columns(category: "Mobile") }
      pub_robot.update_columns(featured: true, updated_at: 2.days.ago)
      third.update_columns(featured: true, updated_at: 1.day.ago)

      get category_path(slug: "mobile-development", featured: "1")

      expect(repos).to eq([third, pub_robot])
    end

    it "lists only public repos using a given equipment name" do
      Equipment.create!(repository_id: pub_robot.id, name: "3d printer")
      Equipment.create!(repository_id: private_laser.id, name: "3d printer")
      get equipment_path(slug: "3d-printer")
      expect(response).to have_http_status(:ok)
      expect(repos.map(&:title)).to eq(["Robot Arm"])
      expect(response.body).not_to include("Laser Secret Prototype")
    end

    it "hides soft-deleted repositories everywhere (Repository default_scope)" do
      pub_robot.update_columns(deleted: true, category: "Mobile")
      get explore_path
      expect(repos).not_to include(pub_robot)
      get search_path(q: "Robot")
      expect(repos).to be_empty
      get category_path(slug: "mobile-development")
      expect(repos).to be_empty
    end

    it "returns an empty page for an unknown slug" do
      get category_path(slug: "nope")
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([])
      get equipment_path(slug: "nope")
      expect(repos).to eq([])
    end

    it "reads the category options once for a known slug and not at all for an unknown one" do
      option_reads = lambda do |path|
        capture_queries(ignore: []) { get path }.grep(/FROM "category_options"/).size
      end

      expect(option_reads.call(category_path(slug: "wearable"))).to eq(1)
      expect(option_reads.call(category_path(slug: "nope"))).to eq(0)
      expect(response).to have_http_status(:ok)
      expect(repos).to eq([])
    end

    it "has no top-level likes or category featured routes" do
      expect(Rails.application.routes.recognize_path("/likes"))
        .to include(controller: "users", action: "show", username: "likes")
      expect { Rails.application.routes.recognize_path("/category/wearable/featured") }
        .to raise_error(ActionController::RoutingError)
    end
  end
end
