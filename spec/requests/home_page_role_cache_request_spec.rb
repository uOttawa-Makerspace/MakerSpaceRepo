# frozen_string_literal: true

require "rails_helper"

# The home page shows a change on the next visit. Its cached fragments hold what every visitor sees alike, keyed on
# everything they show, including full image URLs built from the request's host; each member's own cards (which branch
# on the viewer's role and programs) are drawn on every request.
RSpec.describe "Home page fragment cache key", type: :request, mutant_expression: "StaticPagesController*" do
  let(:password) { "asa32A353#" }
  let!(:user) { create(:user, :regular_user) }

  around do |example|
    store, caching = ActionController::Base.cache_store, ActionController::Base.perform_caching
    ActionController::Base.cache_store = ActiveSupport::Cache::MemoryStore.new
    ActionController::Base.perform_caching = true
    example.run
  ensure
    ActionController::Base.cache_store = store
    ActionController::Base.perform_caching = caching
  end

  before do
    stub_request(:get, %r{\Ahttps://simpli\.events/}).to_return(status: 500)
    stub_request(:post, %r{\Ahttps://[^/]+\.myshopify\.com/}).to_return(status: 500)
    post login_authentication_path, params: { username_email: user.username, password: password }
    expect(response).to redirect_to(root_path)
  end

  def home
    get root_path
    response.body
  end

  # The hrefs inside the "Staff Resources" card (the navbar has its own links).
  def staff_card_links
    card = Nokogiri::HTML(home).css(".home-card").find { |c| c.at_css("h2")&.text == "Staff Resources" }
    card ? card.css("a").map { |a| a["href"] } : []
  end

  it "promotion to staff shows the staff card at once, demotion removes it" do
    expect(home).not_to include("Staff Resources")
    user.change_role!("staff")
    expect(home).to include("Staff Resources")
    expect(response.body).not_to include(admin_settings_path)
    user.change_role!("regular_user")
    expect(home).not_to include("Staff Resources")
  end

  it "promotion to admin shows the admin link at once, demotion to staff removes it" do
    user.change_role!("staff")
    expect(staff_card_links).to include(staff_dashboard_index_path)
    expect(staff_card_links).not_to include(admin_settings_path)
    user.change_role!("admin")
    expect(staff_card_links).to include(admin_settings_path)
    user.change_role!("staff")
    expect(staff_card_links).not_to include(admin_settings_path)
  end

  it "joining the volunteer and development programs swaps their promo for their cards at once" do
    first = home
    expect(first).not_to include("No tasks assigned")
    expect(first).to include(volunteers_path, development_programs_path)
    user.programs.create!(program_type: Program::VOLUNTEER)
    expect(home).to include("No tasks assigned")
    user.programs.create!(program_type: Program::DEV_PROGRAM)
    expect(home).to include("No lessons completed")
  end

  # Image URLs in the cached cards are built from the request's scheme and host. A copy cached for a request
  # made to the server's own address must never be served to visitors of the public host.
  it "keeps the cached cards of one host away from another host" do
    create(:repository)
    image_sources = -> { Nokogiri::HTML(response.body).css("img").filter_map { |img| img["src"] }.grep(%r{/rails/active_storage/}) }

    host! "127.0.0.1:3005"
    get root_path
    expect(image_sources.call).to be_present.and all(start_with("http://127.0.0.1:3005/"))

    host! "staging.example.com"
    get root_path
    expect(image_sources.call).to be_present.and all(start_with("http://staging.example.com/"))
  end

  it "serves a member, a staff member and a guest the same two entries, with nothing of the member in them" do
    personal = { name: "Quilla Fernsby", username: "quillaf", email: "quilla.fernsby@example.com" }
    member = create(:user, :regular_user, **personal)
    staff = create(:user, :staff)
    entries = -> { ActionController::Base.cache_store.instance_variable_get(:@data).keys }
    visit_as = lambda do |viewer|
      reset!
      post login_authentication_path, params: { username_email: viewer.username, password: password } if viewer
      home
    end
    create(:repository)

    visit_as.call(member)
    expect(response.body).to include("Quilla Fernsby")
    first = entries.call
    expect(first.size).to eq(2)

    visit_as.call(staff)
    expect(response.body).to include("Staff Resources")
    expect(entries.call).to match_array(first)

    visit_as.call(nil)
    expect(entries.call).to match_array(first)
    expect(response.body).not_to include(*personal.values)
  end

  describe "after a change, the next visit",
           mutant_expression: ["StaticPagesController#recent_projects", "Repository.load_card_data"] do
    let(:data_cache) { ActiveSupport::Cache::MemoryStore.new }
    let!(:project) { create(:repository, title: "Laser Lantern") }

    before { allow(Rails).to receive(:cache).and_return(data_cache) }

    def page = Nokogiri::HTML(home)

    def explore_titles = page.css("#exploreCarousel .card-title").map(&:text)

    def explore_card(title)
      page.css("#exploreCarousel a.card").find { |card| card.at_css(".card-title").text == title }
    end

    def card_text(heading)
      page.css(".home-card").find { |card| card.at_css("h2")&.text == heading }.text.squish
    end

    it "shows a project's new title" do
      expect(explore_titles).to eq(["Laser Lantern"])
      project.update!(title: "Laser Beacon")
      expect(explore_titles).to eq(["Laser Beacon"])
    end

    it "shows a new project first and drops a removed one" do
      expect(explore_titles).to eq(["Laser Lantern"])
      create(:repository, title: "Drone Frame", created_at: 1.day.from_now)
      create(:repository, title: "Old Arm", created_at: 1.day.ago)
      expect(explore_titles).to eq(["Drone Frame", "Laser Lantern", "Old Arm"])
      project.destroy!
      expect(explore_titles).to eq(["Drone Frame", "Old Arm"])
    end

    it "reads the eight newest projects" do
      older = create_list(:repository, 8, created_at: 1.day.ago)
      home
      read = controller.instance_variable_get(:@recent_projects)
      expect(read.size).to eq(8)
      expect(read.first).to eq(project)
      expect(older - read).to have_attributes(size: 1)
    end

    it "lists only projects shared with everyone" do
      create(:repository, :private, title: "Secret Sled")
      expect(explore_titles).to eq(["Laser Lantern"])
    end

    it "drops a project that leaves the list, and one that is hidden" do
      hidden = create(:repository, title: "Drone Frame")
      expect(explore_titles).to contain_exactly("Laser Lantern", "Drone Frame")
      project.update!(share_type: "private", pword: "sled-secret")
      expect(explore_titles).to eq(["Drone Frame"])
      hidden.hide!(by: hidden.owner)
      expect(explore_titles).to be_empty
    end

    it "shows a project's new first photo" do
      before = explore_card("Laser Lantern").at_css("img")["src"]
      upload = Rack::Test::UploadedFile.new(Rails.root.join("spec/support/assets/avatar.png"), "image/png")
      photo = project.photos.create!(image: upload)
      project.photos.where.not(id: photo.id).destroy_all
      expect(explore_card("Laser Lantern").at_css("img")["src"]).not_to eq(before)
    end

    it "shows an owner's new username on their project" do
      expect(explore_card("Laser Lantern").text).to include(project.owner.username)
      project.owner.update!(username: "renamedmaker")
      expect(explore_card("Laser Lantern").text).to include("by renamedmaker")
    end

    it "shows the store's collections once they are read again" do
      expect(card_text("MakerStore")).not_to include("Filament")
      data_cache.write("HomeStoreCollections",
                       [StoreCollection.new(title: "Filament", url: "https://makerstore.ca/collections/filament",
                                            image_url: "https://cdn.example.com/filament.png")])
      expect(card_text("MakerStore")).to include("Filament")
    end

    it "shows the member's own projects as they are now" do
      own = create(:repository, :private, title: "Secret Sled", owner: user, users: [user])
      expect(card_text("My Repositories")).to include("Secret Sled")
      own.update!(title: "Quiet Sled")
      expect(card_text("My Repositories")).to include("Quiet Sled")
    end

    it "shows the recently opened list the browser holds now" do
      expect(card_text("My Repositories")).not_to include("Fresh Visit")
      cookies[:recently_viewed] = { "/repositories/someone/fresh" => "Fresh Visit" }.to_json
      expect(card_text("My Repositories")).to include("Fresh Visit")
    end

    it "shows the member's new name, badge and skill" do
      expect(page.at_css("#home-skills").text).not_to include("Soldering Basics")
      training = create(:training, name_en: "Soldering Basics")
      session = create(:training_session, training: training)
      create(:certification, user: user, training: training, training_session: session)
      user.update!(name: "Renamed Member")
      expect(page.at_css("#home-hours").text).to include("Renamed Member")
      expect(page.at_css("#home-skills").text).to include("Soldering Basics")
      expect(card_text("Badges")).not_to include("No badges")
      expect(response.body).to include("/badges/")
    end

    it "shows the member's new volunteer task and program track" do
      user.programs.create!(program_type: Program::VOLUNTEER)
      user.programs.create!(program_type: Program::DEV_PROGRAM)
      expect(page.text).not_to include("Sweep the floor", "Track Training")
      task = create(:volunteer_task, title: "Sweep the floor")
      create(:volunteer_task_join, :active, volunteer_task: task, user: user, user_type: "Volunteer")
      training = create(:training, name_en: "Track Training")
      create(:learning_module_track, user: user, learning_module: create(:learning_module, training: training))
      expect(page.text).to include("Sweep the floor", "Track Training")
    end

    it "shows a changed opening-hours calendar" do
      calendar = create(:staff_needed_calendar, role: "open_hours", name: "Wood Shop")
      expect(page.at_css("#filters").text).to include("Wood Shop")
      calendar.update!(name: "Metal Shop")
      expect(page.at_css("#filters").text).to include("Metal Shop")
    end

    it "shows the locker link once lockers are switched on" do
      link = I18n.t("home.general_resources.locker_rentals")
      expect(card_text("General Resources")).not_to include(link)
      LockerOption.lockers_enabled = true
      expect(card_text("General Resources")).to include(link)
    end
  end
end
