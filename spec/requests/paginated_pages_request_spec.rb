# frozen_string_literal: true

require "rails_helper"

# Every list below is paged by pagy at a fixed size. For each page: the first page holds that many records,
# the second page holds the rest (none of them repeated), the page links lead to page 2, and a list that fits
# on one page shows no page links.
RSpec.describe "Paged lists", type: :request do
  let(:password) { "asa32A353#" }

  before { block_external_http! }

  def sign_in(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
    user
  end

  def doc = Nokogiri::HTML(response.body)

  def page_link_hrefs(key = "page")
    doc.css("nav ul.pagination a.page-link").map { |a| a["href"].to_s }.grep(/[?&]#{key}=2(&|\z)/)
  end

  def active_pages = doc.css("nav ul.pagination li.page-item.active").map { |li| li.text.squish }.uniq

  # Gets +path+ for page 1 and page 2 and checks the record texts that +items+ extracts from each.
  # +sizes+ is [records on page 1, records on page 2].
  def expect_two_pages(path, sizes, items:, key: "page", params: {})
    first_page = expect_page(path, 1, sizes.first, items: items, key: key, params: params)
    expect(page_link_hrefs(key)).not_to be_empty
    second_page = expect_page(path, 2, sizes.last, items: items, key: key, params: params)
    expect(second_page & first_page).to be_empty
  end

  # Gets one page of +path+ and checks its record count and active page link; returns its records.
  def expect_page(path, number, size, **opts)
    get path, params: opts[:params].merge(opts[:key] => number)
    records = instance_exec(&opts[:items])
    expect(records.size).to eq(size)
    expect(active_pages).to eq([number.to_s])
    records
  end

  def expect_no_page_links(path, params: {})
    get path, params: params
    expect(response).to have_http_status(:ok)
    expect(doc.css("ul.pagination")).to be_empty
  end

  def rows_of(table_index = 0)
    -> { doc.css("table")[table_index].css("tbody tr").map { |tr| tr.text.squish } }
  end

  describe "orders" do
    let(:shopper) { create(:user, :volunteer_with_dev_program) }

    it "lists 20 of a shopper's completed orders a page" do
      21.times { |i| create(:order, :completed, user: shopper, subtotal: i + 1, total: i + 1) }
      sign_in(shopper)
      expect_two_pages(orders_path, [20, 1], items: rows_of)
    end

    it "pages the admin's all-orders list on its own page key, 20 a page" do
      admin = create(:user, :admin)
      create_list(:order, 21, :completed, user: shopper)
      sign_in(admin)
      get orders_path
      expect(doc.css("table").last.css("tbody tr").size).to eq(20)
      expect(page_link_hrefs("page_all")).not_to be_empty
      get orders_path(page_all: 2)
      expect(doc.css("table").last.css("tbody tr").size).to eq(1)
    end

    it "shows no page links for a single page" do
      create(:order, :completed, user: shopper)
      sign_in(shopper)
      expect_no_page_links(orders_path)
      expect(doc.text.squish).to include("Displaying 1 - 1 of 1 orders")
    end

    describe "page parameter edge cases" do
      before do
        21.times { |i| create(:order, :completed, user: shopper, subtotal: i + 1, total: i + 1) }
        sign_in(shopper)
      end

      it "shows the first page for a page that is not a number" do
        get orders_path(page: "abc")
        expect(response).to have_http_status(:ok)
        expect(doc.css("table tbody tr").size).to eq(20)
        expect(doc.text.squish).to include("Displaying 1 - 20 of 21 orders")
      end

      it "shows the first page for a negative page" do
        get orders_path(page: "-1")
        expect(response).to have_http_status(:ok)
        expect(doc.css("table tbody tr").size).to eq(20)
        expect(doc.text.squish).to include("Displaying 1 - 20 of 21 orders")
      end

      it "shows the empty-list message past the last page" do
        get orders_path(page: 9)
        expect(response).to have_http_status(:ok)
        expect(doc.css("table tbody tr").size).to eq(0)
        expect(doc.text.squish).to include("You have no orders.")
      end
    end

    it "says the range in French on a French page" do
      create(:order, :completed, user: shopper)
      sign_in(shopper)
      get orders_path, params: { locale: "fr" }
      expect(doc.text.squish).to include("Affichage de 1 à 1 sur 1 commandes")
    end
  end

  describe "project kits" do
    let(:member) { create(:user, :regular_user) }

    def kits!(count, user)
      Array.new(count) do
        create(:project_kit, user: user, proficient_project: create(:proficient_project, :with_kit))
      end
    end

    it "lists 20 of a member's kits a page" do
      kits!(21, member)
      sign_in(member)
      expect_two_pages(project_kits_path, [20, 1], items: rows_of)
    end

    it "pages the admin's all-kits list on its own page key, 20 a page" do
      kits!(21, member)
      sign_in(create(:user, :admin))
      get project_kits_path
      expect(doc.css("table").last.css("tbody tr").size).to eq(20)
      expect(page_link_hrefs("page_all")).not_to be_empty
      get project_kits_path(page_all: 2)
      expect(doc.css("table").last.css("tbody tr").size).to eq(1)
    end

    it "shows no page links for a single page" do
      kits!(1, member)
      sign_in(member)
      expect_no_page_links(project_kits_path)
      expect(doc.text.squish).to include("Displaying")
    end
  end

  describe "badges" do
    let(:training) { create(:training, name_en: "Laser EN", skill: create(:skill), has_badge: true) }
    let(:session_record) { create(:training_session, training: training, level: "Intermediate") }
    let(:admin) { create(:user, :admin) }

    def earn!(count)
      count.times do |i|
        earner = create(:user, :regular_user, name: format("Earner %02d", i))
        create(:certification, user: earner, training_session: session_record, training: training, 
level: "Intermediate")
      end
    end

    it "lists 20 badges a page, with the range above and below" do
      earn!(21)
      sign_in(admin)
      expect_two_pages(badges_path, [20, 1], items: -> { doc.css(".col-md-3").map { |c| c.text.squish } })
      get badges_path
      expect(doc.css("ul.pagination").size).to eq(2)
    end

    it "shows no page links for a single page" do
      earn!(1)
      sign_in(admin)
      expect_no_page_links(badges_path)
    end
  end

  describe "exam questions" do
    let(:space) { create(:space) }
    let(:training) { create(:training, spaces: [space]) }
    let(:admin) { create(:user, :admin, space: space) }

    def questions!(count)
      Array.new(count) { |i| create(:question, description: format("Question %02d", i), trainings: [training]) }
    end

    it "lists 50 a page, with page links above and below" do
      questions!(51)
      sign_in(admin)
      expect_two_pages(questions_path, [50, 1], items: rows_of)
      get questions_path
      expect(doc.css("ul.pagination").size).to eq(2)
    end

    it "shows no page links for a single page" do
      questions!(1)
      sign_in(admin)
      expect_no_page_links(questions_path)
    end
  end

  describe "staff training sessions" do
    let(:space) { create(:space) }
    let(:training) { create(:training, spaces: [space]) }
    let!(:trainer) { create(:user, :staff).tap { |u| StaffSpace.create!(user: u, space: space) } }

    # The page has a stray closing tag the HTML4 parser mishandles, so rows are read with the HTML5 parser.
    def session_rows = -> { Nokogiri::HTML5(response.body).css("td.date-cell").map { |td| td.parent.text.squish } }

    def sessions!(count)
      Array.new(count) do |i|
 create(:training_session, user: trainer, training: training, space: space, level: "Beginner", 
created_at: (i + 1).minutes.ago) end
    end

    it "lists 50 a page, with page links above and below" do
      sessions!(51)
      sign_in(trainer)
      expect_two_pages(staff_training_sessions_path, [50, 1], items: session_rows)
      get staff_training_sessions_path
      expect(doc.css("ul.pagination").size).to eq(2)
    end

    it "shows an empty page with a zero range past the last page" do
      sessions!(3)
      sign_in(trainer)
      get staff_training_sessions_path(page: 9)
      expect(response).to have_http_status(:ok)
      expect(session_rows.call.size).to eq(0)
      expect(doc.text.squish).to include("Displaying 0 - 0 of 3 training sessions")
    end

    it "shows the first page for a page that is not a number or is negative" do
      sessions!(3)
      sign_in(trainer)
      %w[abc -1].each do |page|
        get staff_training_sessions_path(page: page)
        expect(session_rows.call.size).to eq(3)
        expect(doc.text.squish).to include("Displaying 1 - 3 of 3 training sessions")
      end
    end

    it "shows no page links for a single page" do
      sessions!(1)
      sign_in(trainer)
      expect_no_page_links(staff_training_sessions_path)
      expect(doc.text.squish).to include("Displaying")
    end
  end

  describe "repository cards" do
    let(:viewer) { create(:user, :regular_user) }

    def repos!(count, **attrs)
      Array.new(count) do |i|
        create(:repository, title: format("Card Repo %02d", i), created_at: (i + 1).minutes.ago, **attrs)
      end
    end

    def titles = -> { doc.css("a, .card .fs-5").map { |t| t.text.squish }.grep(/\ACard Repo \d+\z/).uniq }

    it "pages the explore list 12 a page" do
      repos!(13)
      expect_two_pages(explore_path, [12, 1], items: titles)
    end

    it "pages a search result 12 a page" do
      repos!(13)
      expect_two_pages(search_path, [12, 1], params: { q: "Card Repo" }, items: titles)
    end

    it "pages a category list 12 a page" do
      repos!(13, category: "Mobile")
      expect_two_pages(category_path(slug: "mobile-development"), [12, 1], items: titles)
    end

    it "pages the liked list 12 a page" do
      repos!(13).each { |repo| Like.create!(user_id: viewer.id, repository_id: repo.id) }
      sign_in(viewer)
      expect_two_pages(likes_user_path(viewer.username), [12, 1], items: titles)
    end

    it "pages a profile's repositories 18 a page and shows the range" do
      repos!(19, owner: viewer, users: [viewer])
      sign_in(viewer)
      expect_two_pages(user_path(viewer.username), [18, 1], items: titles)
      get user_path(viewer.username)
      expect(doc.text.squish).to include("Displaying")
    end

    it "shows no page links for a single page" do
      repos!(1)
      expect_no_page_links(explore_path)
      expect_no_page_links(category_path(slug: "mobile-development"))
    end
  end

  describe "volunteer hours" do
    let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }

    def hours!(count)
      Array.new(count) do |i|
        task = create(:volunteer_task, title: format("Hours Task %02d", i))
        create(:volunteer_hour, :approved1, user: volunteer, volunteer_task: task, created_at: (i + 1).minutes.ago)
      end
    end

    it "lists 50 of a volunteer's hours a page" do
      hours!(51)
      sign_in(volunteer)
      expect_two_pages(volunteer_hours_path, [50, 1], items: rows_of)
    end

    it "shows no page links for a single page" do
      hours!(1)
      sign_in(volunteer)
      expect_no_page_links(volunteer_hours_path)
    end
  end

  describe "volunteer tasks" do
    let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }

    def tasks!(count)
      Array.new(count) do |i|
 create(:volunteer_task, title: format("Open Task %02d", i), created_at: (i + 1).minutes.ago) end
    end

    it "lists 50 open tasks a page on the available page key" do
      tasks!(51)
      sign_in(volunteer)
      expect_two_pages(volunteer_tasks_path, [50, 1], key: "page_available",
                       items: -> { doc.css("#available-pane").text.scan(/Open task \d+/i).uniq })
    end

    it "shows no page links for a single page" do
      tasks!(1)
      sign_in(volunteer)
      expect_no_page_links(volunteer_tasks_path)
    end
  end

  describe "project proposals" do
    let(:admin) { create(:user, :admin) }

    def proposals!(count)
      Array.new(count) do |i|
 create(:project_proposal, :approved, title: format("Proposal %02d", i), created_at: (i + 1).minutes.ago) end
    end

    it "lists 20 a page" do
      proposals!(21)
      sign_in(admin)
      expect_two_pages(project_proposals_path, [20, 1],
                       items: -> { doc.css("a").map { |a| a.text.squish }.grep(/\AProposal \d+\z/) })
    end

    it "shows no page links for a single page" do
      proposals!(1)
      sign_in(admin)
      expect_no_page_links(project_proposals_path)
    end
  end
end
