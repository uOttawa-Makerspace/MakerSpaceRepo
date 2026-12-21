# frozen_string_literal: true

require "rails_helper"

# The admin user list and search: which rows show, in which order, how ties are broken so every page
# is stable, what the signed-in tab shows per location, and what bad parameters do.
RSpec.describe "Admin user list order, filter and paging",
  type: :request,
  mutant_expression: [
    "Admin::UsersController#index",
    "Admin::UsersController#load_new_users",
    "Admin::UsersController#load_signed_in_users",
    "Admin::UsersController#order_users",
    "Admin::UsersController#search_users"
  ] do
  include StaffDashboardSpecHelpers

  let(:now) { Time.zone.local(2026, 6, 10, 12, 0, 0) }
  let(:space) { create(:space) }

  around { |example| travel_to(now) { example.run } }

  before do
    block_external_http!
    sign_in_as(:admin, name: "Zed Administrator", username: "zadmin", email: "zadmin@example.com",
      created_at: now - 5.years)
  end

  def make_user(name, created: now, username: nil, email: nil, **attrs)
    username ||= "lst#{name.downcase}"
    email ||= "#{username}@example.com"
    create(:user, :regular_user, username: username, name: name, email: email, created_at: created, **attrs)
  end

  def visit_session(user, signed_in:, signed_out: now + 2.hours, mac: nil)
    create(:lab_session, user: user, space: space, sign_in_time: signed_in, sign_out_time: signed_out, mac_address: mac)
  end

  # Usernames of the listed rows (one per row), leaving out the admin.
  def listed
    Nokogiri::HTML(response.body).css("table.admin-table tr").filter_map { |row| row.at_css("td a")&.text&.strip }
      .select { |username| username.start_with?("lst") }
  end

  describe "the new users tab" do
    let!(:old) { make_user("Old", created: now - 3.days) }
    let!(:mid) { make_user("Mid", created: now - 2.days) }
    let!(:fresh) { make_user("Fresh", created: now - 1.day) }

    it "lists the newest accounts first by default" do
      get admin_users_path
      expect(listed).to eq(%w[lstfresh lstmid lstold])
    end

    it "shows the same list for the explicit new users tab" do
      get admin_users_path(p: "new_users")
      expect(listed).to eq(%w[lstfresh lstmid lstold])
    end

    it "does not show the signed-in heading or the location links" do
      get admin_users_path
      expect(response.body).not_to include(I18n.t("admin_area.users.index.signed_in_heading"))
      expect(response.body).to include(I18n.t("admin_area.users.index.newest_heading"))
    end

    it "includes deleted accounts" do
      make_user("Gone", created: now - 12.hours, deleted: true)
      get admin_users_path
      expect(listed).to eq(%w[lstgone lstfresh lstmid lstold])
    end

    {
      %w[created_at asc] => %w[lstold lstmid lstfresh],
      %w[created_at desc] => %w[lstfresh lstmid lstold],
      %w[users.created_at asc] => %w[lstold lstmid lstfresh],
      %w[username asc] => %w[lstfresh lstmid lstold],
      %w[username desc] => %w[lstold lstmid lstfresh],
      %w[users.username desc] => %w[lstold lstmid lstfresh],
      %w[name asc] => %w[lstfresh lstmid lstold],
      %w[name desc] => %w[lstold lstmid lstfresh]
    }.each do |(sort, direction), expected|
      it "orders by #{sort} #{direction}" do
        get admin_users_path(sort: sort, direction: direction)
        expect(listed).to eq(expected)
      end
    end

    it "keeps a requested sort instead of the default" do
      get admin_users_path(sort: "created_at", direction: "asc")
      expect(listed).to eq(%w[lstold lstmid lstfresh])
    end

    it "orders by newest sign in with users who never signed in at the end" do
      visit_session(old, signed_in: now - 10.days, signed_out: now - 10.days + 1.hour)
      visit_session(fresh, signed_in: now - 20.days, signed_out: now - 20.days + 1.hour)
      get admin_users_path(sort: "lab_sessions.sign_in_time", direction: "desc")
      expect(listed).to eq(%w[lstold lstfresh lstmid])
      get admin_users_path(sort: "lab_sessions.sign_in_time", direction: "asc")
      expect(listed).to eq(%w[lstmid lstfresh lstold])
    end

    it "breaks ties between equal values by user id in the sort direction" do
      first = make_user("Same", username: "lstsame1", created: now - 9.days)
      second = make_user("Same", username: "lstsame2", created: now - 9.days)
      third = make_user("Same", username: "lstsame3", created: now - 9.days)
      expect([first.id, second.id, third.id]).to eq([first.id, second.id, third.id].sort)

      get admin_users_path(sort: "name", direction: "asc")
      expect(listed.grep(/lstsame/)).to eq(%w[lstsame1 lstsame2 lstsame3])
      get admin_users_path(sort: "name", direction: "desc")
      expect(listed.grep(/lstsame/)).to eq(%w[lstsame3 lstsame2 lstsame1])
      get admin_users_path
      expect(listed.grep(/lstsame/)).to eq(%w[lstsame3 lstsame2 lstsame1])
      get admin_users_path(sort: "created_at", direction: "asc")
      expect(listed.grep(/lstsame/)).to eq(%w[lstsame1 lstsame2 lstsame3])
    end

    it "breaks ties between equal sign in times by user id in the sort direction" do
      tied = [make_user("Tie", username: "lsttie1"), make_user("Tie", username: "lsttie2")]
      tied.each { |user| visit_session(user, signed_in: now - 30.days, signed_out: now - 30.days + 1.hour) }
      get admin_users_path(sort: "lab_sessions.sign_in_time", direction: "asc")
      expect(listed.grep(/lsttie/)).to eq(%w[lsttie1 lsttie2])
      get admin_users_path(sort: "lab_sessions.sign_in_time", direction: "desc")
      expect(listed.grep(/lsttie/)).to eq(%w[lsttie2 lsttie1])
    end

    it "reads each user's newest visit when they have several" do
      visit_session(old, signed_in: now - 40.days, signed_out: now - 40.days + 1.hour)
      visit_session(old, signed_in: now - 1.day, signed_out: now - 1.day + 1.hour)
      visit_session(mid, signed_in: now - 5.days, signed_out: now - 5.days + 1.hour)
      get admin_users_path(sort: "lab_sessions.sign_in_time", direction: "desc")
      expect(listed.first(2)).to eq(%w[lstold lstmid])
      expect(listed.count("lstold")).to eq(1)
    end

    describe "paging" do
      before do
        # 25 more users, one minute apart, all older than the three above (and newer than the admin).
        25.times { |i| make_user(format("Page%02d", i), created: now - 10.days - i.minutes) }
      end

      it "fills the first page with the 20 newest and the second with the rest, in order" do
        get admin_users_path
        first_page = listed
        expect(first_page.size).to eq(20)
        expect(first_page.first(3)).to eq(%w[lstfresh lstmid lstold])
        expect(first_page.last).to eq("lstpage16")

        get admin_users_path(page: 2)
        expect(listed).to eq(%w[lstpage17 lstpage18 lstpage19 lstpage20 lstpage21 lstpage22 lstpage23 lstpage24])
      end

      it "pages through a sorted list without repeating or skipping anyone" do
        get admin_users_path(sort: "name", direction: "asc")
        page_one = listed
        get admin_users_path(sort: "name", direction: "asc", page: 2)
        page_two = listed
        expected = User.where("username LIKE 'lst%'").order(:name).pluck(:username)
        expect(page_one + page_two).to eq(expected)
        expect(page_two).not_to be_empty
      end
    end
  end

  describe "bad parameters" do
    let(:alert) { I18n.t("admin.users.invalid_parameters") }

    [
      { sort: "password", direction: "asc" },
      { sort: "name", direction: "sideways" },
      { sort: "name" },
      { direction: "asc" },
      { sort: "name; DROP TABLE users", direction: "asc" },
      { sort: "name", direction: "asc", p: "bogus" },
      { sort: "password", direction: "asc", p: "bogus" },
      { p: "bogus" },
      { p: "signed_in_users", sort: "password", direction: "asc" },
      { p: "signed_in_users", direction: "asc" }
    ].each do |params|
      it "redirects to the plain list with an alert for #{params.inspect}" do
        get admin_users_path(params)
        expect(response).to redirect_to(admin_users_path)
        expect(flash[:alert]).to eq(alert)
      end
    end

    it "shows the alert on the page it redirects to" do
      get admin_users_path(sort: "password", direction: "asc")
      follow_redirect!
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(alert)
    end

    it "redirects an unknown sort on search with an alert" do
      get search_admin_users_path(q: "lst", sort: "password", direction: "asc")
      expect(response).to redirect_to(admin_users_path)
      expect(flash[:alert]).to eq(alert)
    end
  end

  describe "the signed-in tab" do
    let!(:ann) { make_user("Ann", created: now - 4.days) }
    let!(:bob) { make_user("Bob", created: now - 3.days) }
    let!(:cy) { make_user("Cy", created: now - 2.days) }
    let!(:gone) { make_user("Gone", created: now - 1.day, deleted: true) }

    let(:lobby_mac) { "aa:aa:aa:aa:aa:01" }
    let(:shop_mac) { "aa:aa:aa:aa:aa:02" }

    before do
      visit_session(ann, signed_in: now - 3.hours, mac: lobby_mac)
      visit_session(bob, signed_in: now - 1.hour, mac: shop_mac)
      visit_session(cy, signed_in: now - 2.hours, mac: lobby_mac)
      visit_session(gone, signed_in: now - 30.minutes)
    end

    it "lists current visits with the newest sign in first by default" do
      get admin_users_path(p: "signed_in_users")
      expect(listed).to eq(%w[lstgone lstbob lstcy lstann])
    end

    it "shows the signed-in heading and no new-users heading" do
      get admin_users_path(p: "signed_in_users")
      expect(response.body).to include(I18n.t("admin_area.users.index.signed_in_heading"))
      expect(response.body).not_to include(I18n.t("admin_area.users.index.newest_heading"))
    end

    it "carries the default order into the location links" do
      create(:pi_reader, space: space, pi_location: "Lobby", pi_mac_address: lobby_mac)
      get admin_users_path(p: "signed_in_users")
      queries = Nokogiri::HTML(response.body).css(".locations a").map { |link| Rack::Utils.parse_query(URI(link["href"]).query) }
      expect(queries).to all(include("sort" => "sign_in_time", "direction" => "desc", "p" => "signed_in_users"))
      expect(queries.size).to eq(2)
    end

    it "carries a chosen order into the location links" do
      get admin_users_path(p: "signed_in_users", sort: "name", direction: "asc")
      links = Nokogiri::HTML(response.body).css(".locations a")
      expect(Rack::Utils.parse_query(URI(links.first["href"]).query)).to include("sort" => "name", "direction" => "asc")
    end

    it "leaves out visits that have already ended" do
      done = make_user("Done")
      visit_session(done, signed_in: now - 5.hours, signed_out: now - 1.minute)
      get admin_users_path(p: "signed_in_users")
      expect(listed).not_to include("lstdone")
      expect(listed.size).to eq(4)
    end

    it "lists a user once per current visit" do
      visit_session(ann, signed_in: now - 10.minutes)
      get admin_users_path(p: "signed_in_users")
      expect(listed).to eq(%w[lstann lstgone lstbob lstcy lstann])
    end

    {
      %w[lab_sessions.sign_in_time asc] => %w[lstann lstcy lstbob lstgone],
      %w[sign_in_time desc] => %w[lstgone lstbob lstcy lstann],
      %w[name asc] => %w[lstann lstbob lstcy lstgone],
      %w[name desc] => %w[lstgone lstcy lstbob lstann],
      %w[username desc] => %w[lstgone lstcy lstbob lstann],
      %w[created_at asc] => %w[lstann lstbob lstcy lstgone],
      %w[created_at desc] => %w[lstgone lstcy lstbob lstann]
    }.each do |(sort, direction), expected|
      it "orders by #{sort} #{direction}" do
        get admin_users_path(p: "signed_in_users", sort: sort, direction: direction)
        expect(listed).to eq(expected)
      end
    end

    it "breaks ties between visits that signed in together by visit id in the sort direction" do
      %w[One Two Three].each { |name| visit_session(make_user(name), signed_in: now - 7.hours) }
      get admin_users_path(p: "signed_in_users", sort: "sign_in_time", direction: "asc")
      expect(listed.first(3)).to eq(%w[lstone lsttwo lstthree])
      get admin_users_path(p: "signed_in_users", sort: "sign_in_time", direction: "desc")
      expect(listed.last(3)).to eq(%w[lstthree lsttwo lstone])
    end

    it "pages current visits 20 at a time, newest first, without repeats" do
      25.times { |i| visit_session(make_user(format("Many%02d", i)), signed_in: now - 1.day - i.minutes) }
      get admin_users_path(p: "signed_in_users")
      page_one = listed
      get admin_users_path(p: "signed_in_users", page: 2)
      page_two = listed
      expect(page_one.size).to eq(20)
      expect(page_one.first(4)).to eq(%w[lstgone lstbob lstcy lstann])
      expect(page_one.last(2)).to eq(%w[lstmany14 lstmany15])
      expect(page_two).to eq((16..24).map { |i| format("lstmany%02d", i) })
    end

    describe "filtered by location" do
      before do
        create(:pi_reader, space: space, pi_location: "Lobby", pi_mac_address: lobby_mac)
        create(:pi_reader, space: space, pi_location: "Shop", pi_mac_address: shop_mac)
      end

      it "shows only the visits that signed in at that location" do
        get admin_users_path(p: "signed_in_users", location: "Lobby")
        expect(listed).to eq(%w[lstcy lstann])
        get admin_users_path(p: "signed_in_users", location: "Shop")
        expect(listed).to eq(%w[lstbob])
      end

      it "ignores the case of the location" do
        get admin_users_path(p: "signed_in_users", location: "lOBBY")
        expect(listed).to eq(%w[lstcy lstann])
      end

      it "shows every visit when no location is chosen" do
        get admin_users_path(p: "signed_in_users", location: "")
        expect(listed).to eq(%w[lstgone lstbob lstcy lstann])
      end

      it "shows nothing for a location without readers" do
        get admin_users_path(p: "signed_in_users", location: "Attic")
        expect(listed).to be_empty
        expect(response.body).to include(I18n.t("admin_area.users.index.no_users"))
      end

      it "keeps the chosen order inside a location" do
        get admin_users_path(p: "signed_in_users", location: "Lobby", sort: "name", direction: "desc")
        expect(listed).to eq(%w[lstcy lstann])
        get admin_users_path(p: "signed_in_users", location: "Lobby", sort: "name", direction: "asc")
        expect(listed).to eq(%w[lstann lstcy])
      end

      it "marks the chosen location in the location bar" do
        get admin_users_path(p: "signed_in_users", location: "Shop")
        current = Nokogiri::HTML(response.body).css(".locations td.current").map { |cell| cell.text.squish }
        expect(current).to eq(["Shop"])
      end
    end
  end

  describe "search" do
    let!(:first) { make_user("Match", username: "lstmatch1", created: now - 1.day) }
    let!(:second) { make_user("Match", username: "lstmatch2", created: now - 1.day) }
    let!(:third) { make_user("Match", username: "lstmatch3", created: now - 1.day) }
    let!(:newer) { make_user("Match", username: "lstmatch4", created: now - 1.hour) }
    let!(:older) { make_user("Match", username: "lstmatch5", created: now - 2.days) }

    it "orders matches by newest account first, then by newest id, without a sort" do
      get search_admin_users_path(q: "lstmatch")
      expect(listed).to eq(%w[lstmatch4 lstmatch3 lstmatch2 lstmatch1 lstmatch5])
    end

    it "orders by the chosen column and breaks ties by id in that direction" do
      get search_admin_users_path(q: "lstmatch", sort: "name", direction: "asc")
      expect(listed).to eq(%w[lstmatch1 lstmatch2 lstmatch3 lstmatch4 lstmatch5])
      get search_admin_users_path(q: "lstmatch", sort: "name", direction: "desc")
      expect(listed).to eq(%w[lstmatch5 lstmatch4 lstmatch3 lstmatch2 lstmatch1])
    end

    it "orders by newest sign in with ties broken by id in that direction" do
      visit_session(first, signed_in: now - 6.days, signed_out: now - 6.days + 1.hour)
      visit_session(second, signed_in: now - 6.days, signed_out: now - 6.days + 1.hour)
      get search_admin_users_path(q: "lstmatch", sort: "lab_sessions.sign_in_time", direction: "asc")
      expect(listed).to eq(%w[lstmatch3 lstmatch4 lstmatch5 lstmatch1 lstmatch2])
      get search_admin_users_path(q: "lstmatch", sort: "lab_sessions.sign_in_time", direction: "desc")
      expect(listed).to eq(%w[lstmatch2 lstmatch1 lstmatch5 lstmatch4 lstmatch3])
    end

    it "searches only the chosen column" do
      make_user("Needle", username: "lstother1", email: "lstmatchmail@example.com")
      get search_admin_users_path(q: "lstmatch", filter: "Name")
      expect(listed).to eq([])
      get search_admin_users_path(q: "lstmatch", filter: "Username")
      expect(listed.size).to eq(5)
      get search_admin_users_path(q: "lstmatchmail", filter: "Email")
      expect(listed).to eq(%w[lstother1])
      get search_admin_users_path(q: "lstmatchmail", filter: "Username")
      expect(listed).to eq([])
    end

    it "searches name, email and username when the filter is unknown or missing" do
      make_user("Needle", username: "lstother2", email: "needlemail@example.com")
      make_user("Other Name", username: "lstneedle")
      make_user("Zed Needle", username: "lstother3")
      get search_admin_users_path(q: "needle", filter: "Nonsense")
      expect(listed).to contain_exactly("lstother2", "lstneedle", "lstother3")
      get search_admin_users_path(q: "needle")
      expect(listed).to contain_exactly("lstother2", "lstneedle", "lstother3")
    end

    it "includes deleted accounts" do
      make_user("Match", username: "lstmatch6", created: now - 3.days, deleted: true)
      get search_admin_users_path(q: "lstmatch6")
      expect(listed).to eq(%w[lstmatch6])
    end

    it "pages matches 20 at a time in order" do
      20.times { |i| make_user("Extra", username: format("lstextra%02d", i), created: now - 3.days - i.minutes) }
      get search_admin_users_path(q: "lst")
      page_one = listed
      get search_admin_users_path(q: "lst", page: 2)
      expect(page_one.size).to eq(20)
      expect(page_one.first(5)).to eq(%w[lstmatch4 lstmatch3 lstmatch2 lstmatch1 lstmatch5])
      expect(page_one.last).to eq("lstextra14")
      expect(listed).to eq(%w[lstextra15 lstextra16 lstextra17 lstextra18 lstextra19])
    end
  end
end
