# frozen_string_literal: true

require "rails_helper"

# Chunk 17: StaticPagesController (homepage, info pages, forms).
#
# StaticPagesController < SessionsController. Its only before_actions are
# session_expiry / current_user / no_container, so EVERY page is public: a
# guest has `current_user = User.new`, never nil.
#
# The homepage calls two external services (Simpli.events workshops, Shopify
# collections). A failure of the feed (non-2xx, timeout, garbage JSON, wrong
# shape) is logged and reported and yields [] so the page still renders
# (spec/requests/home_feed_fetch_request_spec.rb covers the caching).
# spec/support/webmock.rb installs happy-path empty stubs; the examples below
# re-stub them to exercise each failure mode.
RSpec.describe "Static pages", type: :request, mutant_expression: "StaticPagesController*" do
  let(:simpli_url) { %r{\Ahttps://simpli\.events/api/organizer/} }
  let(:shopify_url) { %r{\Ahttps://[^/]+\.myshopify\.com/admin/api/} }

  def stub_simpli(**response)
    stub_request(:get, simpli_url).to_return(**response)
  end

  def stub_shopify(**response)
    stub_request(:post, shopify_url).with(body: /collections\(first: 8\)/).to_return(**response)
  end

  def future_ms(offset_hours)
    (Time.current + offset_hours.hours).to_i * 1000
  end

  def event_json(name, start_ms)
    { "name" => name, "startTime" => start_ms }
  end

  describe "GET / (homepage) integration failure modes", mutant_expression: "StaticPagesController#home" do
    context "Simpli.events" do
      it "lists upcoming events from the API (sorted, max 5, past ones dropped)" do
        events = [
          event_json("Past Workshop", future_ms(-5)),
          *(1..6).map { |i| event_json("Workshop #{i}", future_ms(i)) }.reverse
        ]
        stub_simpli(status: 200, body: { events: events }.to_json)
        get root_path
        expect(response).to have_http_status(:ok)
        workshops = controller_workshops
        expect(workshops.map(&:name)).to eq((1..5).map { |i| "Workshop #{i}" })
      end

      it "renders http(s) workshop links as links" do
        stub_simpli(status: 200, body: { events: [{ "name" => "Fine", "startTime" => future_ms(2), "link" => "https://simpli.events/e/1" }] }.to_json)
        get root_path
        expect(response.body).to include('href="https://simpli.events/e/1"')
      end

      it "uses the feed picture as a background only when it is an http(s) URL" do
        events = [
          { "name" => "Pic", "startTime" => future_ms(1), "picture" => "https://img.example.test/a.png" },
          { "name" => "Bad", "startTime" => future_ms(2), "picture" => "javascript:alert(1)" },
          { "name" => "Quote", "startTime" => future_ms(3), "picture" => "https://img.example.test/a');color:red;('.png" }
        ]
        stub_simpli(status: 200, body: { events: events }.to_json)
        get root_path
        expect(response.body).to include("url('https://img.example.test/a.png')")
        expect(response.body).not_to include("javascript:")
        expect(response.body).not_to match(/url\('https:\/\/img\.example\.test\/a'\)/)
        expect(response.body.scan("background-image").size).to eq(2)
      end

      it "renders a workshop without a link when the feed link is not http(s)" do
        events = ["javascript:alert(1)", "data:text/html,x", "//evil.example.test/x", ""].each_with_index.map do |link, i|
          { "name" => "Odd #{i}", "startTime" => future_ms(i + 1), "link" => link }
        end
        stub_simpli(status: 200, body: { events: events }.to_json)
        get root_path
        expect(response.body).to include("Odd 0", "Odd 3")
        expect(response.body).not_to include("javascript:", "data:text", "//evil.example.test")
      end

      it "renders with no workshops when the API answers 500" do
        stub_simpli(status: 500, body: "boom")
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_workshops).to eq([])
      end

      it "renders with no workshops when the API answers 404" do
        stub_simpli(status: 404, body: "")
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_workshops).to eq([])
      end

      it "renders with no workshops when the request times out" do
        stub_simpli(body: "").then.to_timeout
        stub_request(:get, simpli_url).to_timeout
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_workshops).to eq([])
      end

      it "renders with no workshops when the connection is refused" do
        stub_request(:get, simpli_url).to_raise(Errno::ECONNREFUSED)
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_workshops).to eq([])
      end

      it "renders with no workshops when the body is not JSON" do
        stub_simpli(status: 200, body: "<html>maintenance</html>")
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_workshops).to eq([])
      end

      it "renders with no workshops when the JSON has no events key" do
        stub_simpli(status: 200, body: { error: "nope" }.to_json)
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_workshops).to eq([])
      end

      it "renders with no workshops when an event lacks startTime" do
        stub_simpli(status: 200, body: { events: [{ "name" => "No time" }] }.to_json)
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_workshops).to eq([])
      end

      it "renders with no workshops when events is not an array" do
        stub_simpli(status: 200, body: { events: "garbage" }.to_json)
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_workshops).to eq([])
      end
    end

    context "Shopify collections" do
      def shopify_body(nodes)
        { data: { collections: { nodes: nodes } } }.to_json
      end

      let(:node) do
        { "id" => "gid://shopify/Collection/1", "handle" => "3d-printing", "title" => "3D Printing",
          "description" => "d", "image" => { "url" => "https://cdn.example.test/a.png" } }
      end

      it "maps collections to makerstore links" do
        stub_shopify(status: 200, body: shopify_body([node]))
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_links).to eq(
          [StoreCollection.new(title: "3D Printing", url: "https://makerstore.ca/collections/3d-printing",
                               image_url: "https://cdn.example.test/a.png")]
        )
        expect(response.body).to include("https://makerstore.ca/collections/3d-printing")
      end

      it "shows each collection's title once to screen readers: the card image beside it is decorative" do
        stub_shopify(status: 200, body: shopify_body([node]))
        get root_path
        card = Nokogiri::HTML(response.body).css("#storeCarousel a.card").find { |a| a["href"] == "https://makerstore.ca/collections/3d-printing" }
        expect(card.at_css(".card-title").text).to eq("3D Printing")
        expect(card.at_css("img")["src"]).to eq("https://cdn.example.test/a.png")
        expect(card.at_css("img")["alt"]).to eq("")
      end

      it "leaves out a collection that has no image (image nil)" do
        stub_shopify(status: 200, body: shopify_body([node.merge("image" => nil)]))
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_links).to eq([])
      end

      it "falls back to no links when Shopify answers 500" do
        stub_shopify(status: 500, body: "x")
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_links).to eq([])
      end

      it "falls back to no links when Shopify times out" do
        stub_request(:post, shopify_url).with(body: /collections\(first: 8\)/).to_timeout
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_links).to eq([])
      end

      it "falls back to no links when the body is garbage" do
        stub_shopify(status: 200, body: "not json at all")
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_links).to eq([])
      end

      it "falls back to no links when data is null" do
        stub_shopify(status: 200, body: { data: nil }.to_json)
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_links).to eq([])
      end

      it "falls back to no links when the collections key is missing" do
        stub_shopify(status: 200, body: { data: {} }.to_json)
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_links).to eq([])
      end

      # The homepage queries the configured store with only its shop_name and access token.
      describe "store host and credentials" do
        let(:makerspace_url) { %r{\Ahttps://fake-shop\.myshopify\.com/admin/api/} }

        def stub_makerspace
          stub_request(:post, makerspace_url).with(body: /collections\(first: 8\)/)
                                             .to_return(status: 200, body: shopify_body([node]), headers: { "Content-Type" => "application/json" })
        end

        def stub_only_access_token!(token, shop_name: "fake-shop")
          creds = Rails.application.credentials
          allow(creds).to receive(:dig).with(:test, :shopify).and_return({ shop_name: shop_name, password: token }.compact)
          allow(creds).to receive(:[]).with(:test).and_return({ shopify: { shop_name: shop_name, password: token }.compact })
        end

        it "queries the store credentials shop_name names, never the production store" do
          stub = stub_makerspace
          get root_path
          expect(stub).to have_been_requested
          expect(controller_links.size).to eq(1)
          expect(a_request(:post, /uottawa-makerspace/)).not_to have_been_made
        end

        it "returns no links without calling Shopify when there is no shop_name" do
          stub_only_access_token!("shpat_only_token", shop_name: nil)
          get root_path
          expect(response).to have_http_status(:ok)
          expect(controller_links).to eq([])
          expect(a_request(:post, /myshopify/)).not_to have_been_made
        end

        it "coerces an all-digit (Integer) access token to a String instead of letting sorbet raise" do
          digits = 1_234_567_890_123_456
          stub_only_access_token!(digits)
          stub = stub_makerspace
          get root_path
          expect(stub).to have_been_requested
          expect(a_request(:post, makerspace_url).with(headers: { "X-Shopify-Access-Token" => digits.to_s })).to have_been_made
          expect(controller_links.size).to eq(1)
        end

        it "logs and reports only the error class when the query fails; an all-digit token never reaches either" do
          digits = 1_234_567_890_123_456
          stub_only_access_token!(digits)
          logged = []
          reports = []
          allow(Rails.logger).to receive(:error) { |m = nil, &blk| logged << (m || blk&.call).to_s }
          allow(Rails.logger).to receive(:warn) { |m = nil, &blk| logged << (m || blk&.call).to_s }
          allow(Rails.error).to receive(:report) { |error, **opts| reports << [error.message, opts] }
          stub_request(:post, makerspace_url).to_raise(SocketError.new("failed with token #{digits}"))
          get root_path
          expect(response).to have_http_status(:ok)
          expect(controller_links).to eq([])
          expect(logged.join("\n")).to include("Failed to fetch Shopify collections: SocketError")
          expect(logged.join("\n")).not_to include(digits.to_s)
          expect(reports.size).to eq(1)
          expect(reports.inspect).not_to include(digits.to_s)
        end

        it "works with only the shop_name and access token present (no api_key or api_version)" do
          stub_only_access_token!("shpat_only_token")
          allow(Rails.logger).to receive(:warn)
          stub = stub_makerspace
          get root_path
          expect(response).to have_http_status(:ok)
          expect(stub).to have_been_requested
          expect(a_request(:post, makerspace_url).with(headers: { "X-Shopify-Access-Token" => "shpat_only_token" })).to have_been_made
          expect(controller_links.size).to eq(1)
        end
      end

      it "returns no links without calling Shopify when there is no access token" do
        allow(Rails.application.credentials).to receive(:dig).with(:test, :shopify).and_return({})
        allow(Rails.application.credentials).to receive(:[]).with(:test).and_return({ shopify: {} })
        get root_path
        expect(response).to have_http_status(:ok)
        expect(controller_links).to eq([])
        expect(a_request(:post, /myshopify/)).not_to have_been_made
      end
    end

    it "renders when BOTH integrations fail at once" do
      stub_simpli(status: 503, body: "")
      stub_request(:post, shopify_url).with(body: /collections\(first: 8\)/).to_timeout
      get root_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('id="home"')
      expect(controller_workshops).to eq([])
      expect(controller_links).to eq([])
    end
  end

  # The controller exposes assigns only through the view; read them back from
  # the rendered page's source of truth: instance variables via the request.
  def controller_workshops
    controller.instance_variable_get(:@workshops)
  end

  def controller_links
    controller.instance_variable_get(:@makerstore_links)
  end

  describe "GET / (homepage) content", mutant_expression: "StaticPagesController#home" do
    it "renders for a guest with the public sections and no user widgets" do
      get root_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('id="home"')
      expect(response.body).to include("home-hours")
      expect(response.body).not_to include("home-userinfo")
      expect(controller.instance_variable_get(:@user_skills)).to eq([])
      expect(controller.instance_variable_get(:@user_tracks)).to eq([])
    end

    it "shows recent PUBLIC repositories only (private repos never listed)" do
      pub = create(:repository, title: "Public Gizmo Project")
      priv = create(:repository, :private, title: "Secret Private Project")
      get root_path
      recent = controller.instance_variable_get(:@recent_projects)
      expect(recent).to include(pub)
      expect(recent).not_to include(priv)
    end

    it "renders a card with the owner and photo for each of several recent repositories" do
      repos = create_list(:repository, 3)
      get root_path
      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      repos.each do |repo|
        card = page.css("a.card").find { |node| node.text.include?(repo.title) }
        expect(card).to be_present
        expect(card.text).to include(repo.owner.username)
        expect(card.at_css("img")["src"]).to include("active_storage")
      end
    end

    it "shows the explore cards' images as decorative beside their titles" do
      with_photo = create(:repository, title: "Photo Gizmo")
      without_photo = create(:repository, title: "Plain Gizmo")
      without_photo.photos.destroy_all
      get root_path
      cards = Nokogiri::HTML(response.body).css("#exploreCarousel a.card")
      [with_photo, without_photo].each do |repo|
        card = cards.find { |node| node.at_css(".card-title").text == repo.title }
        expect(card.at_css("img")["alt"]).to eq("")
      end
    end

    it "gives the explore placeholder image its pixel size and shows the whole square logo" do
      create(:repository, title: "Plain Gizmo").photos.destroy_all
      get root_path
      cards = Nokogiri::HTML(response.body).css("#exploreCarousel a.card")
      placeholder = cards.find { |node| node.at_css(".card-title").text == "Plain Gizmo" }.at_css("img")
      expect(placeholder["src"]).to include("C_square")
      expect([placeholder["width"], placeholder["height"]]).to eq(%w[273 273])
      expect(placeholder["class"].split).to include("object-fit-contain")
    end

    it "gives the Makerstore placeholder card its pixel size and shows the whole square logo" do
      get root_path
      card = Nokogiri::HTML(response.body).css("#storeCarousel a.card").find { |a| a["href"] == "https://makerstore.ca" }
      image = card.at_css("img")
      expect(image["src"]).to include("C_square")
      expect([image["width"], image["height"]]).to eq(%w[273 273])
      expect(image["class"].split).to include("object-fit-contain")
    end

    it "gives the welcome photo its pixel size and a smaller copy for small screens" do
      get root_path
      image = Nokogiri::HTML(response.body).at_css("#home-hours img")
      expect(image["alt"]).to eq("SITE")
      expect(image["src"]).to match(%r{/site-(?!800w)[^/]+\.jpg\z})
      expect([image["width"], image["height"]]).to eq(%w[2000 1333])
      expect(image["srcset"]).to match(/site-800w[^ ]*\.jpg 800w, .+site[^ ]*\.jpg 2000w\z/)
      expect(image["sizes"]).to be_present
    end

    it "describes the site for search results in the page head" do
      get root_path
      descriptions = Nokogiri::HTML(response.body).css('head meta[name="description"]').map { |m| m["content"] }
      expect(descriptions).to eq(["MakerRepo is the uOttawa Makerspace's platform. " \
                                  "Share and download projects for 3D printers, CNCs, Arduino and much more!"])
    end

    it "describes the site in French when the page is in French" do
      get root_path, params: { locale: "fr" }
      descriptions = Nokogiri::HTML(response.body).css('head meta[name="description"]').map { |m| m["content"] }
      expect(descriptions).to eq([I18n.t("common.meta_description", locale: :fr)])
      expect(descriptions.first).to start_with("MakerRepo est la plateforme")
    end

    it "lists contact infos flagged show_hours (name order)" do
      create(:contact_info, name: "Zeta Lab", show_hours: true)
      create(:contact_info, name: "Alpha Lab", show_hours: true)
      create(:contact_info, name: "Hidden Lab", show_hours: false)
      get root_path
      expect(controller.instance_variable_get(:@contact_info).map(&:name)).to eq(["Alpha Lab", "Zeta Lab"])
    end

    it "greets a signed-in user by name" do
      user = sign_in_as(:regular)
      get root_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(user.name)
    end

    it "lists a volunteer's active joins on open tasks with a link to each task, and leaves out closed ones" do
      user = sign_in_as(:regular)
      user.programs.create!(program_type: Program::VOLUNTEER)
      space = create(:space, name: "Task Lab")
      open_task = create(:volunteer_task, space: space, title: "Sweep the workshop floor")
      closed_task = create(:volunteer_task, space: space, title: "Archived chore", status: "completed")
      [open_task, closed_task].each do |task|
        create(:volunteer_task_join, :active, volunteer_task: task, user: user, user_type: "Volunteer")
      end

      get root_path

      expect(response.body).to include("Sweep the workshop floor")
      expect(response.body).to include(%(href="#{volunteer_task_path(open_task.id)}"))
      expect(response.body).not_to include("Archived chore")
    end

    it "lists a volunteer's open task that has no space" do
      user = sign_in_as(:regular)
      user.programs.create!(program_type: Program::VOLUNTEER)
      task = create(:volunteer_task, space: nil, title: "Remote paperwork")
      create(:volunteer_task_join, :active, volunteer_task: task, user: user, user_type: "Volunteer")

      get root_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Remote paperwork")
    end

    it "lists a volunteer's shadowing shifts with the space name, and shows a shift without a space by its time alone" do
      user = sign_in_as(:regular)
      user.programs.create!(program_type: Program::VOLUNTEER)
      space = create(:space, name: "Brunsfield Centre")
      start_time = Time.zone.parse("2030-01-07 10:00")
      create(:shadowing_hour, user: user, space: space, start_time: start_time, end_time: start_time + 3.hours)
      create(:shadowing_hour, user: user, space: nil, start_time: start_time + 1.day, end_time: start_time + 1.day + 3.hours)

      get root_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Brunsfield Centre")
      expect(response.body.scan("shadowing-list").size).to eq(1)
      expect(response.body.scan("10:00 - 13:00").size).to eq(2)
      expect(response.body.scan("list-header").size).to eq(1)
    end

    it "leaves out a stored shadowing shift that has no start or end time" do
      user = sign_in_as(:regular)
      user.programs.create!(program_type: Program::VOLUNTEER)
      start_time = Time.zone.parse("2030-01-07 10:00")
      create(:shadowing_hour, user: user, start_time: start_time, end_time: start_time + 3.hours)
      create(:shadowing_hour, user: user).update_column(:end_time, nil)
      create(:shadowing_hour, user: user).update_column(:start_time, nil)
      create(:shadowing_hour, user: user).update_columns(start_time: nil, end_time: nil)

      get root_path

      expect(response).to have_http_status(:ok)
      expect(response.body.scan("10:00 - 13:00").size).to eq(1)
    end

    it "leaves out a task whose joins have all ended, however many rows there are" do
      user = sign_in_as(:regular)
      user.programs.create!(program_type: Program::VOLUNTEER)
      task = create(:volunteer_task, space: create(:space), title: "Twice ended chore")
      create(:volunteer_task_join, :left, volunteer_task: task, user: user, user_type: "Volunteer")
      create(:volunteer_task_join, :not_active, volunteer_task: task, user: user, user_type: "Volunteer")

      get root_path

      expect(response.body).not_to include("Twice ended chore")
    end

    it "leaves out inactive joins and shows at most five tasks, newest first" do
      user = sign_in_as(:regular)
      user.programs.create!(program_type: Program::VOLUNTEER)
      space = create(:space)
      6.times do |i|
        task = create(:volunteer_task, space: space, title: "Chore number #{i}")
        create(:volunteer_task_join, :active, volunteer_task: task, user: user, user_type: "Volunteer",
                                     updated_at: i.hours.ago)
      end
      dropped = create(:volunteer_task, space: space, title: "Dropped chore")
      create(:volunteer_task_join, :not_active, volunteer_task: dropped, user: user, user_type: "Volunteer")

      get root_path

      expect(response.body).to include("Chore number 0", "Chore number 4")
      expect(response.body).not_to include("Chore number 5")
      expect(response.body).not_to include("Dropped chore")
    end

    it "does not hide a failing task query behind an empty list" do
      sign_in_as(:regular)
      allow_any_instance_of(User).to receive(:volunteer_task_joins).and_raise(ActiveRecord::StatementInvalid)

      get root_path

      expect(response).to have_http_status(:internal_server_error)
    end

    it "shows the staff resources card to staff only" do
      sign_in_as(:regular)
      get root_path
      expect(response.body).not_to include(admin_settings_path)
      expect(response.body).not_to include(staff_dashboard_index_path)
    end

    it "shows staff links to staff and the admin settings link to admins only" do
      sign_in_as(:staff)
      get root_path
      expect(response.body).to include(staff_dashboard_index_path)
      expect(response.body).not_to include(%(href="#{admin_settings_path}"))
    end

    it "shows the admin settings link to an admin" do
      sign_in_as(:admin)
      get root_path
      expect(response.body).to include(%(href="#{admin_settings_path}"))
    end

    it "lists the user's certifications and track progress for a signed-in user", :aggregate_failures do
      user = sign_in_as(:regular)
      cert = create(:certification, user: user)
      session = cert.training_session
      get root_path
      expect(controller.instance_variable_get(:@user_skills)).to eq([[session.training.name_en, session.level]])
    end

    it "a guest gets empty member sections and neither program card" do
      get root_path
      %i[@user_skills @user_tracks @volunteer_program_shadowing_scheduled @volunteer_program_your_tasks].each do |ivar|
        expect(controller.instance_variable_get(ivar)).to eq([])
      end
      expect(controller.instance_variable_get(:@hours_calendars)).not_to be_nil
      expect(response.body).not_to include(I18n.t("home.volunteer_program.no_shifts_scheduled"))
      expect(response.body).not_to include(I18n.t("home.development_program.no_devs"))
      expect(response.body).not_to include('id="home-skills"')
    end

    it "shows a guest the public cards only" do
      get root_path
      headings = Nokogiri::HTML(response.body).css("h2").map { |h| h.text.squish }
      expect(headings).to eq(["Shortcuts", "General Resources", "Welcome to MakerRepo", "Explore", "Makerstore",
                              "Create a MakerRepo account", "Want to know when our next big event is happening?",
                              "Workshops this week"])
      expect(response.body).not_to include('id="home-userinfo"', 'id="home-skills"', I18n.t("home.badges.header"))
    end

    it "runs no member queries for a guest" do
      sqls = selects_on("certifications", "learning_modules", "learning_module_tracks", "volunteer_task_joins",
                        "shadowing_hours") { get root_path }
      expect(response).to have_http_status(:ok)
      expect(sqls).to be_empty
    end

    it "a signed-in member outside both programs sees the skills card but neither program card" do
      sign_in_as(:regular)
      get root_path
      expect(response.body).to include('id="home-skills"', I18n.t("home.skills.no_skills"))
      expect(response.body).not_to include(I18n.t("home.volunteer_program.no_shifts_scheduled"))
      expect(response.body).not_to include(I18n.t("home.development_program.no_devs"))
    end

    it "lists at most five certifications as skills" do
      user = sign_in_as(:regular)
      6.times { create(:certification, user: user) }
      get root_path
      expect(controller.instance_variable_get(:@user_skills).size).to eq(5)
      expect(response.body).not_to include(I18n.t("home.skills.no_skills"))
    end

    it "a volunteer with no shifts or tasks sees the empty volunteer card" do
      user = sign_in_as(:regular)
      user.programs.create!(program_type: Program::VOLUNTEER)
      get root_path
      expect(response.body).to include(I18n.t("home.volunteer_program.no_shifts_scheduled"),
                                        I18n.t("home.volunteer_program.no_tasks_assigned"))
      expect(response.body).not_to include(I18n.t("home.development_program.no_devs"))
    end

    it "a development-program member with no tracks sees the empty development card" do
      user = sign_in_as(:regular)
      user.programs.create!(program_type: Program::DEV_PROGRAM)
      get root_path
      expect(response.body).to include(I18n.t("home.development_program.no_devs"))
      expect(response.body).not_to include(I18n.t("home.volunteer_program.no_shifts_scheduled"))
    end

    it "shows each training's completed tracks against every module of that training" do
      user = sign_in_as(:regular)
      user.programs.create!(program_type: Program::DEV_PROGRAM)
      training = create(:training, name_en: "Laser Cutting Basics")
      modules = create_list(:learning_module, 3, training: training)
      create(:learning_module_track, :completed, user: user, learning_module: modules[0])
      create(:learning_module_track, user: user, learning_module: modules[1])
      other = create(:learning_module, training: create(:training, name_en: "Soldering Basics"))
      create(:learning_module_track, user: user, learning_module: other)

      get root_path

      expect(controller.instance_variable_get(:@user_tracks))
        .to contain_exactly(["Laser Cutting Basics", "1/3"], ["Soldering Basics", "0/1"])
      expect(response.body).to include("Laser Cutting Basics", "1/3")
      expect(response.body).not_to include(I18n.t("home.development_program.no_devs"))
    end

    it "locale param switches the page language and sticks in the session" do
      get root_path, params: { locale: "fr" }
      expect(response).to have_http_status(:ok)
      expect(session[:locale].to_s).to eq("fr")
      get root_path
      expect(session[:locale].to_s).to eq("fr")
    end

    it "ignores an unsupported locale param: default locale, bad value not stored" do
      get root_path, params: { locale: "xx" }
      expect(response).to have_http_status(:ok)
      expect(session[:locale]).to be_nil
    end

    it "does not 500 on an unsupported locale already in the session" do
      get root_path, params: { locale: "fr" }
      allow_any_instance_of(ActionDispatch::Request).to receive(:session).and_wrap_original do |m, *a|
        m.call(*a).tap { |sess| sess[:locale] = "xx" }
      end
      get root_path
      expect(response).to have_http_status(:ok)
    end

    it "does not leak the request locale into the calling thread" do
      get root_path, params: { locale: "fr" }
      expect(I18n.locale).to eq(I18n.default_locale)
    end
  end

  describe "home_user_widgets" do
    it "is an action with no route of its own: the path falls into the /:username catch-all" do
      expect(Rails.application.routes.recognize_path("/home_user_widgets"))
        .to include(controller: "users", action: "show", username: "home_user_widgets")
    end
  end

  describe "static info pages are public" do
    {
      "/about" => :about_path, "/contact" => :contact_path, "/terms_of_service" => :tos_path,
      "/hours" => :hours_path, "/calendar" => :calendar_path, "/get_involved" => :get_involved_path,
      "/resources" => :resources_path, "/labs" => :labs_path, "/forgot_password" => :forgot_password_path
    }.each do |path, helper|
      it "GET #{path} answers 200 for a guest and a signed-in user" do
        expect(public_send(helper)).to eq(path)
        get path
        expect(response).to have_http_status(:ok)
        sign_in_as(:regular)
        get path
        expect(response).to have_http_status(:ok)
      end
    end

    it "contact page lists ALL contact infos (including those hidden from the homepage hours)" do
      create(:contact_info, name: "Shown Lab", email: "shown@example.test", show_hours: true)
      create(:contact_info, name: "Quiet Lab", email: "quiet@example.test", show_hours: false)
      get contact_path
      expect(response.body).to include("Shown Lab", "Quiet Lab", "quiet@example.test")
    end
  end

  describe "GET /hours (saved opening hours)", mutant_expression: "StaticPagesController#hours" do
    let!(:contact) { create(:contact_info, name: "Main Lab", show_hours: true) }

    before do
      contact.opening_hours.create!(
        target_en: "Student hours", target_fr: "Horaires etudiants", closed_all_week: :open,
        monday_closed_all_day: :open, monday_opening: "09:00", monday_closing: "17:30",
        tuesday_closed_all_day: :closed, wednesday_closed_all_day: :hidden,
        notes_en: "<div>Bring your card</div>", notes_fr: "<div>Apportez votre carte</div>"
      )
    end

    it "shows each saved period as a table of days with times, closed days and notes" do
      get hours_path

      page = Nokogiri::HTML(response.body)
      table = page.at_css("#opening-hours table")
      expect(table.at_css("caption").text).to include("Student hours")
      expect(page.at_css("#opening-hours").text).to include("Main Lab")
      expect(table.css("th[scope=col]").map { |th| th.text.strip }).to eq(%w[Day Hours])
      rows = table.css("tbody tr").to_h { |tr| [tr.at_css("th").text.strip, tr.at_css("td").text.strip] }
      expect(rows["Monday"]).to eq("09:00 - 17:30")
      expect(rows["Tuesday"]).to eq("CLOSED")
      expect(rows).not_to have_key("Wednesday")
      expect(page.at_css("#opening-hours").text).to include("Bring your card")
    end

    it "shows a day with only one time saved by that time alone" do
      contact.opening_hours.create!(target_en: "Partial", target_fr: "Partiel", closed_all_week: :open,
                                    thursday_closed_all_day: :open, thursday_opening: "10:00",
                                    friday_closed_all_day: :open, friday_closing: "16:00")

      get hours_path

      rows = Nokogiri::HTML(response.body).css("#opening-hours section").last.css("tbody tr")
      expect(rows.to_h { |tr| [tr.at_css("th").text.strip, tr.at_css("td").text.strip] }).to eq(
        "Thursday" => "From 10:00", "Friday" => "Until 16:00"
      )
    end

    it "shows the French text when the locale is French" do
      get hours_path, params: { locale: "fr" }

      expect(response.body).to include("Horaires etudiants", "Lundi", "Apportez votre carte")
    end

    it "says a period closed all week is closed and lists no days" do
      contact.opening_hours.create!(target_en: "Summer", target_fr: "Ete", closed_all_week: :closed)

      get hours_path

      summer = Nokogiri::HTML(response.body).css("#opening-hours section").find { |node| node.text.include?("Summer") }
      expect(summer.text).to include("CLOSED")
      expect(summer.css("table")).to be_empty
    end

    it "leaves out periods hidden for the week and contacts not flagged to show hours" do
      contact.opening_hours.create!(target_en: "Secret", target_fr: "Secret", closed_all_week: :hidden)
      other = create(:contact_info, name: "Other Lab", show_hours: false)
      other.opening_hours.create!(target_en: "Other hours", target_fr: "Autres", closed_all_week: :open)

      get hours_path

      expect(response.body).not_to include("Secret", "Other hours")
    end
  end

  describe "GET /hours.json", mutant_expression: "StaticPagesController#hours" do
    it "is an empty list while no contact info is flagged show_hours" do
      create(:contact_info, name: "Unlisted", show_hours: false)
      get hours_path(format: :json)
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq([])
    end

    it "lists a show_hours contact info with its opening hours" do
      info = create(:contact_info, name: "Hours Lab", show_hours: true)
      get hours_path(format: :json)
      expect(response).to have_http_status(:ok)
      body = JSON.parse(response.body)
      expect(body.map { |c| c["name"] }).to eq(["Hours Lab"])
      expect(body.first["opening_hours"]).to be_an(Array)
      expect(body.first["opening_hours"].size).to eq(info.opening_hours.count)
    end

    it "gives each contact's fields and each period's whole record, in the order they were added" do
      info = create(:contact_info, name: "Hours Lab", show_hours: true)
      periods = %w[Term Summer].map do |target|
        info.opening_hours.create!(target_en: target, target_fr: target, closed_all_week: :open)
      end

      get hours_path(format: :json)

      contact = response.parsed_body.sole
      expect(contact.keys).to eq(%w[name email address phone_number show_hours opening_hours])
      expect(contact["opening_hours"]).to eq(periods.map { |period| period.reload.as_json })
    end

    def period(contact, target, closed_all_week)
      contact.opening_hours.create!(target_en: target, target_fr: target, closed_all_week: closed_all_week)
    end

    def listed_period_ids
      get hours_path(format: :json)
      expect(response).to have_http_status(:ok)
      response.parsed_body.map { |contact| contact["opening_hours"].map { |listed| listed["id"] } }
    end

    it "leaves out a period hidden for the week, and keeps a closed one" do
      info = create(:contact_info, name: "Hours Lab", show_hours: true)
      period(info, "Secret", :hidden)
      closed = period(info, "Term", :closed)

      expect(listed_period_ids).to eq([[closed.id]])
    end

    it "lists several contacts, each with its own periods" do
      shown = ["Alpha Lab", "Beta Lab"].map do |name|
        period(create(:contact_info, name: name, show_hours: true), "Term", :open)
      end

      expect(listed_period_ids).to eq(shown.map { |listed| [listed.id] })
    end
  end

  describe "GET /open_hours (JSON from ICS feeds)", mutant_expression: "StaticPagesController#open_hours" do
    it "returns [] when no open_hours calendars exist" do
      get open_hours_path
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq([])
    end

    it "returns [] (not an error) when the ICS feed fails" do
      create(:staff_needed_calendar, role: "open_hours", calendar_url: "https://calendar.example.test/feed.ics")
      stub_request(:get, "https://calendar.example.test/feed.ics").to_return(status: 500, body: "")
      get open_hours_path
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq([])
    end

    it "returns the calendar with no events when the ICS feed times out" do
      create(:staff_needed_calendar, role: "open_hours", calendar_url: "https://calendar.example.test/feed.ics")
      stub_request(:get, "https://calendar.example.test/feed.ics").to_timeout
      get open_hours_path
      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json.size).to eq(1)
      expect(json.first["events"]).to eq([])
    end

    # Happy path: what production serves to the opening-hours calendar of the home and hours pages
    # (app/javascript/controllers/hours_calendar_controller.js): the occurrences of each calendar in the range the
    # calendar asks for, as Toronto times with their offset. Time is frozen because events (and modified instances)
    # that ended more than 2 months ago, and series whose last occurrence was, are left out. The examples run under
    # a UTC process zone (the Docker image sets no TZ); one example also runs under America/Toronto.
    describe "happy path with a Google-style ICS feed" do
      let(:feed_url) { "https://calendar.example.test/feed.ics" }
      let(:ics) { File.binread(Rails.root.join("spec/fixtures/files/open_hours_google.ics")) }
      let(:source_id) { Digest::MD5.hexdigest(feed_url) }
      let(:process_tz) { "UTC" }
      # The two weeks around the 2026-11-01 clock change.
      let(:range) { { start: "2026-10-25", end: "2026-11-08" } }

      around do |example|
        original_tz = ENV["TZ"]
        ENV["TZ"] = process_tz
        travel_to(Time.utc(2026, 10, 28, 16, 0, 0)) { example.run }
      ensure
        ENV["TZ"] = original_tz
      end

      def fetch_sources(params = range)
        get open_hours_path, params: params
        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq("application/json")
        JSON.parse(response.body)
      end

      def event_named(source, id)
        source["events"].find { |e| e["id"] == id }
      end

      # The id of the weekly series' occurrence at a Toronto wall time.
      def weekly_at(*wall) = "weekly-1@google.com@#{RecurrenceRule::ZONE.local(*wall).to_i}"

      context "with one space calendar and an explicit color" do
        let!(:space) { create(:space, name: "Makerspace") }
        let(:sources) { fetch_sources }
        let(:source) { sources.first }

        before do
          create(:staff_needed_calendar, role: "open_hours", space: space, name: "Ignored when space present",
                                         color: "#112233", calendar_url: feed_url)
          stub_request(:get, feed_url).to_return(status: 200, body: ics)
        end

        it "returns one event source keyed by the MD5 of the feed URL, carrying the stored color and the occurrences" do
          expect(sources.size).to eq(1)
          expect(source.keys).to eq(%w[id color events])
          expect(source["id"]).to eq(source_id)
          expect(source["color"]).to eq("#112233")
          expect(source["events"].map { |e| e["id"] }).to eq(
            ["oneoff-1@google.com", "allday-1@google.com", weekly_at(2026, 10, 26, 9), weekly_at(2026, 11, 4, 9),
             "weekly-1@google.com_1793628000"]
          )
          expect(source["events"].map { |e| e.dig("extendedProps", "name") }.uniq).to eq(["Makerspace"])
          expect(source["events"].map { |e| e["groupId"] }.uniq).to eq([source_id])
        end

        it "sends the current week when no range is given" do
          expect(fetch_sources({})).to eq(fetch_sources(start: "2026-10-25", end: "2026-11-01"))
          expect(fetch_sources({}).first["events"].map { |e| e["id"] })
            .to eq(["oneoff-1@google.com", "allday-1@google.com", weekly_at(2026, 10, 26, 9)])
        end

        it "emits a one-off timed event as Toronto time with its offset" do
          expect(event_named(source, "oneoff-1@google.com")).to eq(
            "id" => "oneoff-1@google.com",
            "groupId" => source_id,
            "title" => "Special Tour",
            "extendedProps" => { "name" => "Makerspace", "description" => "Guest tour", "occurrenceStart" => "2026-10-29T14:00:00Z" },
            "allDay" => false,
            "display" => "auto",
            "start" => "2026-10-29T10:00:00-04:00",
            "end" => "2026-10-29T12:00:00-04:00"
          )
        end

        # DTSTART;VALUE=DATE:20261030 is the calendar date Oct 30 in Toronto, whatever the process zone.
        it "emits an all-day event on its own dates under a UTC process zone" do
          expect(event_named(source, "allday-1@google.com")).to include(
            "title" => "Closed for Maintenance", "allDay" => true, "start" => "2026-10-30", "end" => "2026-10-31"
          )
        end

        context "when the process zone is America/Toronto" do
          let(:process_tz) { "America/Toronto" }

          it "emits the same all-day event" do
            event = event_named(source, "allday-1@google.com")
            expect(event).to include("allDay" => true, "start" => "2026-10-30", "end" => "2026-10-31")
          end
        end

        it "emits each occurrence of the weekly series in the range, without a repeat rule" do
          expect(event_named(source, weekly_at(2026, 10, 26, 9))).to eq(
            "id" => weekly_at(2026, 10, 26, 9),
            "groupId" => source_id,
            "title" => "Open Hours",
            # DESCRIPTION is folded in the feed (CRLF + space, RFC 5545 3.1) and "\," is an escaped comma
            "extendedProps" => {
              "name" => "Makerspace",
              "description" => "Regular hours - open to all members, bring your membership card and wear closed-toe shoes on the shop floor.",
              "occurrenceStart" => "2026-10-26T13:00:00Z"
            },
            "allDay" => false,
            "display" => "auto",
            "start" => "2026-10-26T09:00:00-04:00",
            "end" => "2026-10-26T17:00:00-04:00"
          )
          expect(source["events"]).to all(satisfy { |e| !e.key?("rrule") && !e.key?("duration") })
        end

        it "leaves out the exception date and the overridden slot, and emits the override exactly once" do
          starts = source["events"].select { |e| e["title"] == "Open Hours" }.map { |e| e["start"] }
          expect(starts).to eq(%w[2026-10-26T09:00:00-04:00 2026-11-04T09:00:00-05:00])
          override_id = "weekly-1@google.com_1793628000"
          expect(source["events"].count { |e| e["id"] == override_id }).to eq(1)
          # The id suffix 1793628000 is the RECURRENCE-ID epoch: 2026-11-02T14:00:00Z == 09:00 EST (the original slot).
          expect(event_named(source, override_id)).to include(
            "title" => "Open Hours (late start)",
            "extendedProps" => { "name" => "Makerspace", "description" => "Late start", "occurrenceStart" => "2026-11-02T18:00:00Z" },
            "start" => "2026-11-02T13:00:00-05:00",
            "end" => "2026-11-02T17:00:00-05:00"
          )
        end

        it "keeps Toronto wall-clock on both sides of the 2026-11-01 DST change (EDT then EST)" do
          timed = source["events"].reject { |e| e["allDay"] }
          expect(timed.flat_map { |e| [e["start"], e["end"]] }).to all(match(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d-0[45]:00\z/))
          expect(event_named(source, weekly_at(2026, 11, 4, 9)).values_at("start", "end"))
            .to eq(%w[2026-11-04T09:00:00-05:00 2026-11-04T17:00:00-05:00])
        end

        it "drops non-recurring events that ended more than 2 months ago" do
          expect(fetch_sources(start: "2026-06-07", end: "2026-06-14").first["events"].map { |e| e["title"] }).not_to include("Old Workshop")
        end

        it "drops a series that ended more than 2 months ago together with its old modified instance" do
          titles = fetch_sources(start: "2026-06-01", end: "2026-06-30").first["events"].map { |e| e["title"] }
          expect(titles).to eq([])
        end
      end

      it "gives each space's calendar its own event source (two sources)" do
        other_url = "https://calendar.example.test/other.ics"
        wood_shop = create(:space, name: "Wood Shop")
        electronics_lab = create(:space, name: "Electronics Lab")
        create(:staff_needed_calendar, role: "open_hours", space: wood_shop, color: "#aa0000", calendar_url: feed_url)
        create(:staff_needed_calendar, role: "open_hours", space: electronics_lab, color: "#00aa00", calendar_url: other_url)
        stub_request(:get, feed_url).to_return(status: 200, body: ics)
        stub_request(:get, other_url).to_return(status: 200, body: ics)

        sources = fetch_sources.sort_by { |s| s["color"] }
        expect(sources.map { |s| s["id"] }).to eq([Digest::MD5.hexdigest(other_url), Digest::MD5.hexdigest(feed_url)])
        expect(sources.map { |s| s["color"] }).to eq(%w[#00aa00 #aa0000])
        expect(sources.map { |s| s["events"].map { |e| e.dig("extendedProps", "name") }.uniq }).to eq([["Electronics Lab"], ["Wood Shop"]])
        expect(sources.map { |s| s["events"].size }).to eq([5, 5])
        expect(sources.map { |s| s["events"].map { |e| e["groupId"] }.uniq }).to eq(sources.map { |s| [s["id"]] })
      end

      it "falls back to the calendar's own name when the space is nil, and a generated rgba color when none is stored" do
        create(:staff_needed_calendar, role: "open_hours", space: nil, name: "Front Desk", calendar_url: feed_url)
        stub_request(:get, feed_url).to_return(status: 200, body: ics)

        source = fetch_sources.first
        expect(source["events"].map { |e| e.dig("extendedProps", "name") }.uniq).to eq(["Front Desk"])
        expect(source["color"]).to eq("rgba(18, 151, 161, 1.0)")
      end

      it "falls back to \"Unnamed Calendar\" when neither space nor calendar name exists" do
        create(:staff_needed_calendar, role: "open_hours", space: nil, name: "", calendar_url: feed_url)
        stub_request(:get, feed_url).to_return(status: 200, body: ics)

        expect(fetch_sources.first["events"].map { |e| e.dig("extendedProps", "name") }.uniq).to eq(["Unnamed Calendar"])
      end

      it "ignores calendars whose role is not open_hours" do
        create(:staff_needed_calendar, role: nil, calendar_url: feed_url)
        expect(fetch_sources).to eq([])
        expect(a_request(:get, feed_url)).not_to have_been_made
      end
    end
  end

  describe "POST /join_team_program", mutant_expression: "StaticPagesController#join_team_program" do
    it "asks a guest to sign in and creates nothing" do
      expect { post join_team_program_path }.not_to change(Program, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You need to sign in to join the Teams Program.")
    end

    it "joins a signed-in user to the Teams program" do
      user = sign_in_as(:regular)
      expect { post join_team_program_path }.to change { user.programs.where(program_type: Program::TEAMS).count }.by(1)
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to start_with("You have successfully joined the Teams Program!")
    end

    it "is idempotent for a user already in the program" do
      user = sign_in_as(:regular)
      post join_team_program_path
      expect { post join_team_program_path }.not_to change(Program, :count)
      expect(flash[:alert]).to eq("You are already part of the Teams Program.")
      expect(user.programs.where(program_type: Program::TEAMS).count).to eq(1)
    end
  end

  describe "POST /reset_password (forgot password form)", mutant_expression: "StaticPagesController#reset_password" do
    it "emails a reset link to an existing account (delivered outcome)" do
      user = create(:user, :regular_user)
      deliveries.clear
      perform_enqueued_jobs { patch reset_password_path, params: { email: " #{user.email.upcase} " } }
      expect(response).to have_http_status(:ok)
      expect(flash[:notice]).to eq("A reset link email has been sent to the email if the account exists.")
      expect(deliveries.size).to eq(1)
      expect(deliveries.last.to).to eq([user.email])
    end

    it "gives the same answer and sends nothing for an unknown email (no account enumeration)" do
      deliveries.clear
      patch reset_password_path, params: { email: "nobody@example.test" }
      expect(response).to have_http_status(:ok)
      expect(flash[:notice]).to eq("A reset link email has been sent to the email if the account exists.")
      expect(deliveries).to be_empty
    end

    it "rejects a blank email without sending anything" do
      deliveries.clear
      patch reset_password_path, params: { email: "" }
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to eq("Please enter an email address.")
      expect(deliveries).to be_empty
    end

    it "is reachable by a signed-in user too" do
      sign_in_as(:regular)
      patch reset_password_path, params: { email: "nobody@example.test" }
      expect(response).to have_http_status(:ok)
    end

    it "looks up no account for an address longer than 254 characters and gives the same answer" do
      deliveries.clear
      perform_enqueued_jobs { patch reset_password_path, params: { email: "#{'a' * 250}@example.test" } }
      expect(response).to have_http_status(:ok)
      expect(flash[:notice]).to eq("A reset link email has been sent to the email if the account exists.")
      expect(deliveries).to be_empty
    end

    it "sends at most three reset mails an hour to one address, with the same answer every time" do
      user = create(:user, :regular_user)
      deliveries.clear
      4.times { perform_enqueued_jobs { patch reset_password_path, params: { email: user.email } } }
      expect(response).to have_http_status(:ok)
      expect(flash[:notice]).to eq("A reset link email has been sent to the email if the account exists.")
      expect(deliveries.size).to eq(3)
    end
  end

  describe "POST /report_repository/:repository_id", mutant_expression: "StaticPagesController#report_repository" do
    let(:repo) { create(:repository) }

    it "asks a guest to log in and sends nothing" do
      deliveries.clear
      post report_repository_path(repo)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Please login if you wish to report this repository")
      expect(deliveries).to be_empty
    end

    it "emails the report to the support inbox for a signed-in user (via POST)" do
      user = sign_in_as(:regular)
      deliveries.clear
      perform_enqueued_jobs do
        post report_repository_path(repo), headers: { "HTTP_REFERER" => "http://www.example.com/back" }
      end
      expect(response).to redirect_to("http://www.example.com/back")
      expect(flash[:alert]).to eq("Repository has been reported")
      expect(deliveries.size).to eq(1)
      expect(deliveries.last.to).to eq(["uottawa.makerepo@gmail.com"])
      expect(deliveries.last.subject).to eq("Repository #{repo.title} reported")
      expect(deliveries.last.from).to eq(["ceedinfo@makerepo.com"])
      expect(deliveries.last.reply_to).to eq([user.email])
    end

    it "redirects to root when there is no referer" do
      sign_in_as(:regular)
      post report_repository_path(repo)
      expect(response).to redirect_to(root_path)
    end

    # reporting is a POST; a plain GET (link, image tag, prefetch) does not email the support inbox
    it "does not send the email, on a plain GET" do
      sign_in_as(:regular)
      deliveries.clear
      get "/report_repository/#{repo.id}"
      expect(flash[:alert]).not_to eq("Repository has been reported")
      expect(deliveries).to be_empty
    end

    it "renders the report as a confirm-guarded POST button on the repository page" do
      sign_in_as(:regular)
      get repository_path(repo.user_username, repo)
      form = Nokogiri::HTML5(response.body).at_css(%(form[action="/report_repository/#{repo.id}"]))
      expect(form.at_css("button[disabled][data-controller='confirmation']")["data-confirmation-message-value"]).to be_present
    end

    it "raises RecordNotFound for an unknown repository (signed in)" do
      sign_in_as(:regular)
      post report_repository_path(repository_id: 0)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "recently opened list on the homepage", mutant_expression: "StaticPagesController#home" do
    it "shows only links that are paths on this site and renders the page for a tampered cookie" do
      sign_in_as(:regular)
      cookie = {
        "/someone/12" => "Good one",
        "//evil.example/x" => "Protocol relative",
        "javascript:alert(1)" => "Script link",
        "https://evil.example/" => "Absolute link",
        "/\\evil.example" => "Backslash",
        "/\t/evil.example" => "Tab",
        "/someone/13" => ["not", "a title"]
      }
      cookies[:recently_viewed] = JSON.generate(cookie)
      get root_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('<a href="/someone/12">').and include("Good one")
      %w[evil.example javascript:alert Protocol Script Absolute Backslash].each { |text| expect(response.body).not_to include(text) }
      expect(response.body).not_to include("Tab</a>")
    end

    it "says nothing was opened when the cookie holds no usable link" do
      sign_in_as(:regular)
      cookies[:recently_viewed] = '{"javascript:alert(1)":"x"}'
      get root_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("javascript:alert")
      expect(response.body).to include(I18n.t("home.shortcuts.no_recently_opened"))
    end
  end

  describe "account and newsletter cards on the homepage", mutant_expression: "StaticPagesController#home" do
    def home_card_headings
      Nokogiri::HTML(response.body).css("h2").map { |h| h.text.squish }
    end

    it "shows a guest the newsletter card with its sign-up link" do
      get root_path
      card = Nokogiri::HTML(response.body).at_css("#home-big-newsletter")
      expect(card.at_css("h2").text.squish).to eq(I18n.t("home.newsletter.header"))
      expect(card.at_css("a.btn")["href"]).to eq(I18n.t("home.newsletter.url"))
    end

    it "shows a signed-in member their usual cards and the newsletter card" do
      sign_in_as(:regular)
      get root_path
      expect(home_card_headings).to match(["Shortcuts", "General Resources", "My Repositories", "Recently Opened",
                                           a_string_starting_with("Welcome to MakerRepo"), "Explore", "Makerstore",
                                           "Badges", "Skills",
                                           "Want to know when our next big event is happening?",
                                           "Workshops this week"])
      expect(response.body).to include('id="home-big-newsletter"', 'id="home-userinfo"')
      expect(response.body).not_to include('id="home-create-account"', I18n.t("home.account.header"))
    end

    it "shows a guest the account card above the newsletter card, linking to sign-up and sign-in" do
      get root_path
      doc = Nokogiri::HTML(response.body)
      card = doc.at_css("#home-create-account")
      expect(card.at_css("h2").text.squish).to eq("Create a MakerRepo account")
      expect(card.at_css("a.btn")["href"]).to eq(new_user_path)
      expect(card.css("a").map { |link| [link.text.squish, link["href"]] })
        .to eq([["Create an account", new_user_path], ["Sign in", login_path]])
      cards = doc.css("#home-create-account, #home-big-newsletter").map { |c| c["id"] }
      expect(cards).to eq(%w[home-create-account home-big-newsletter])
    end

    it "shows the account card in French when the page is in French" do
      get root_path, params: { locale: "fr" }
      card = Nokogiri::HTML(response.body).at_css("#home-create-account")
      expect(card.at_css("h2").text.squish).to eq("Créer un compte MakerRepo")
      expect(card.css("a").map(&:text).map(&:squish)).to eq(["Créer un compte", "Se connecter"])
    end
  end
end
