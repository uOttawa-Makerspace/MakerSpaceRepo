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

    it "shows an empty page with no range line past the last page" do
      sessions!(3)
      sign_in(trainer)
      get staff_training_sessions_path(page: 9)
      expect(response).to have_http_status(:ok)
      expect(session_rows.call.size).to eq(0)
      expect(doc.text.squish).not_to include("Displaying")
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

    it "pages an equipment list 12 a page" do
      repos!(13).each { |repo| Equipment.create!(repository_id: repo.id, name: "Laser Cutter") }
      expect_two_pages(equipment_path(slug: "laser-cutter"), [12, 1], items: titles)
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

    it "counts every task of a list on its card and its tab, on each page" do
      create(:volunteer_task_join, :active, volunteer_task: create(:volunteer_task, title: "Taken"), user: volunteer)
      create_list(:volunteer_task, 2, status: "completed")
      tasks!(51)
      sign_in(volunteer)

      [1, 2].each do |number|
        get volunteer_tasks_path(page_available: number, page_assigned: number, page_completed: number)
        numbers = doc.css(".row.g-3 .card-body .h2").map { |value| value.text.squish }
        badges = %w[available assigned completed].map { |tab| doc.at_css("##{tab}-tab .badge").text.squish }
        expect([numbers, badges]).to eq([%w[51 1 2], %w[51 1 2]])
      end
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

  # The lists below were paged with pagy's own page bar; they now share the page bar of the lists above. The
  # checks avoid the bar's markup, so they hold for either: the page-2 link carries the list's own page key, and
  # the rows are read from the text.
  describe "lists with their own page key" do
    def hrefs_to_page_two(key) = doc.css("a[href]").map { |a| a["href"].to_s }.grep(/[?&]#{key}=2(&|\z)/)

    # The distinct names matching +pattern+ shown on the page.
    def names(pattern) = doc.text.scan(pattern).uniq

    # Gets +path+ twice: the first page lists +sizes.first+ names and links to page 2 under +key+, the second
    # page lists the rest, none repeated.
    def expect_pages_under(key, path, pattern, sizes, params: {})
      get path, params: params
      first_page = names(pattern)
      expect(first_page.size).to eq(sizes.first)
      expect(hrefs_to_page_two(key)).not_to be_empty
      get path, params: params.merge(key => 2)
      expect(names(pattern).size).to eq(sizes.last)
      expect(names(pattern) & first_page).to be_empty
    end

    def expect_no_links_to_page_two(key, path)
      get path
      expect(response).to have_http_status(:ok)
      expect(hrefs_to_page_two(key)).to be_empty
    end

    describe "volunteer task requests" do
      let(:staff) { create(:user, :staff) }

      def requests!(count, label, approval)
        Array.new(count) do |i|
          task = create(:volunteer_task, title: format("%s Task %02d", label, i))
          create(:volunteer_task_request, user: create(:user, :volunteer_with_volunteer_program), volunteer_task: task,
                 approval: approval, created_at: (i + 1).minutes.ago, updated_at: (i + 1).minutes.ago)
        end
      end

      before { sign_in(staff) }

      it "pages the pending requests 15 a page on their own key" do
        requests!(16, "Waiting", nil)
        expect_pages_under("page_pending", volunteer_task_requests_path, /Waiting Task \d+/i, [15, 1])
      end

      it "pages the processed requests 15 a page on their own key" do
        requests!(16, "Done", true)
        expect_pages_under("page_processed", volunteer_task_requests_path, /Done Task \d+/i, [15, 1])
      end

      it "moves one list without moving the other" do
        requests!(16, "Waiting", nil)
        requests!(16, "Done", true)
        get volunteer_task_requests_path, params: { page_processed: 2 }
        expect([names(/Waiting Task \d+/i).size, names(/Done Task \d+/i).size]).to eq([15, 1])
        get volunteer_task_requests_path, params: { page_pending: 2 }
        expect([names(/Waiting Task \d+/i).size, names(/Done Task \d+/i).size]).to eq([1, 15])
      end

      it "pages the pending list that the search returns" do
        requests!(16, "Waiting", nil)
        get search_pending_volunteer_task_requests_path
        expect(names(/Waiting Task \d+/i).size).to eq(15)
        expect(hrefs_to_page_two("page_pending")).not_to be_empty
      end

      it "pages the processed list that the search returns" do
        requests!(16, "Done", true)
        get search_processed_volunteer_task_requests_path
        expect(names(/Done Task \d+/i).size).to eq(15)
        expect(hrefs_to_page_two("page_processed")).not_to be_empty
      end

      it "shows no page links for a single page" do
        requests!(1, "Waiting", nil)
        requests!(1, "Done", true)
        expect_no_links_to_page_two("page_pending", volunteer_task_requests_path)
        expect(hrefs_to_page_two("page_processed")).to be_empty
      end
    end

    describe "volunteer hour requests and per-volunteer totals" do
      let(:staff) { create(:user, :staff) }

      def hours!(count, label, approval)
        Array.new(count) do |i|
          task = create(:volunteer_task, title: format("%s Hours %02d", label, i))
          create(:volunteer_hour, volunteer_task: task, total_time: 1, approval: approval,
                 created_at: (i + 1).minutes.ago)
        end
      end

      before { sign_in(staff) }

      it "pages the new requests 15 a page on the new page key" do
        hours!(16, "Fresh", nil)
        expect_pages_under("new_page", volunteer_hour_requests_volunteer_hours_path, /Fresh Hours \d+/, [15, 1])
      end

      it "pages the old requests 15 a page on the old page key" do
        hours!(16, "Old", true)
        expect_pages_under("old_page", volunteer_hour_requests_volunteer_hours_path, /Old Hours \d+/, [15, 1])
      end

      it "moves one list without moving the other" do
        hours!(16, "Fresh", nil)
        hours!(16, "Old", true)
        get volunteer_hour_requests_volunteer_hours_path, params: { old_page: 2 }
        expect([names(/Fresh Hours \d+/).size, names(/Old Hours \d+/).size]).to eq([15, 1])
        get volunteer_hour_requests_volunteer_hours_path, params: { new_page: 2 }
        expect([names(/Fresh Hours \d+/).size, names(/Old Hours \d+/).size]).to eq([1, 15])
      end

      it "shows no page links for a single page" do
        hours!(1, "Fresh", nil)
        hours!(1, "Old", true)
        expect_no_links_to_page_two("new_page", volunteer_hour_requests_volunteer_hours_path)
        expect(hrefs_to_page_two("old_page")).to be_empty
      end

      it "puts each page bar below its table, not inside it" do
        hours!(16, "Fresh", nil)
        hours!(16, "Old", true)
        get volunteer_hour_requests_volunteer_hours_path
        expect(doc.css("table .pagination")).to be_empty
        expect(doc.css("table + nav .pagination, table + div .pagination").size).to eq(2)
      end

      it "puts the volunteers' page bar below the table" do
        Array.new(16) { |i| create(:user, :volunteer_with_volunteer_program, name: format("Below %02d", i)) }
              .each { |user| create(:volunteer_hour, user: user, total_time: 1, approval: true) }
        get volunteer_hour_per_user_volunteer_hours_path
        expect(doc.css("table .pagination")).to be_empty
        expect(doc.css("table + nav .pagination, table + div .pagination")).not_to be_empty
      end

      it "pages the volunteers with hours 15 a page" do
        users = Array.new(16) { |i| create(:user, :volunteer_with_volunteer_program, name: format("Hourly %02d", i)) }
        users.each { |user| create(:volunteer_hour, user: user, total_time: 1, approval: true) }
        expect_pages_under("page", volunteer_hour_per_user_volunteer_hours_path, /Hourly \d+/, [15, 1])
      end

      it "shows no page links for a single page of volunteers" do
        create(:volunteer_hour, total_time: 1, approval: true)
        expect_no_links_to_page_two("page", volunteer_hour_per_user_volunteer_hours_path)
      end
    end

    describe "a volunteer's approved requests" do
      let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }

      def approved!(count)
        Array.new(count) do |i|
          task = create(:volunteer_task, title: format("Earned Task %02d", i))
          create(:volunteer_task_request, :approved, user: volunteer, volunteer_task: task,
                 created_at: (i + 1).minutes.ago)
        end
      end

      before { sign_in(volunteer) }

      it "lists 15 a page" do
        approved!(16)
        expect_pages_under("page", my_stats_volunteers_path, /Earned Task \d+/i, [15, 1])
      end

      it "shows no page links for a single page" do
        approved!(1)
        expect_no_links_to_page_two("page", my_stats_volunteers_path)
      end
    end

    describe "deleted repositories" do
      let(:owner) { create(:user, :regular_user) }

      def deleted!(count)
        Array.new(count) do |i|
          create(:repository, owner: owner, title: format("Removed Repo %02d", i), users: [owner]).tap do |repo|
            repo.hide!(by: owner)
            repo.update_columns(updated_at: (i + 1).minutes.ago)
          end
        end
      end

      before { sign_in(create(:user, :admin)) }

      it "lists 25 a page" do
        deleted!(26)
        expect_pages_under("page", admin_deleted_repositories_path, /Removed Repo \d+/, [25, 1])
      end

      it "shows no page links for a single page" do
        deleted!(1)
        expect_no_links_to_page_two("page", admin_deleted_repositories_path)
      end
    end

    describe "admin training sessions" do
      before { sign_in(create(:user, :admin)) }

      def sessions!(count)
        trainer = create(:user, :admin)
        Array.new(count) { |i| create(:training_session, user: trainer, created_at: (i + 1).minutes.ago) }
      end

      def session_rows = doc.css("table tbody tr").size

      it "lists 20 a page" do
        sessions!(21)
        get admin_training_sessions_path
        expect(session_rows).to eq(20)
        expect(hrefs_to_page_two("page")).not_to be_empty
        get admin_training_sessions_path, params: { page: 2 }
        expect(session_rows).to eq(1)
      end

      it "shows no page links for a single page" do
        sessions!(1)
        expect_no_links_to_page_two("page", admin_training_sessions_path)
      end
    end

    describe "repository comments" do
      let(:owner) { create(:user, :regular_user) }
      let(:repo) { create(:repository, owner: owner, users: [owner]) }

      def comments!(count)
        Array.new(count) do |i|
          create(:comment, repository: repo, user: owner, content: format("Remark %02d", i),
                 created_at: (i + 1).minutes.ago)
        end
      end

      it "lists 5 a page" do
        comments!(6)
        expect_pages_under("page", repository_path(owner.username, repo.slug), /Remark \d+/, [5, 1],
                           params: { comment_filter: "newest" })
      end

      it "shows no page links for a single page" do
        comments!(1)
        expect_no_links_to_page_two("page", repository_path(owner.username, repo.slug))
      end
    end

    describe "repositories linked to a project proposal" do
      let(:proposal) { create(:project_proposal, :approved) }

      def linked!(count)
        Array.new(count) do |i|
          create(:repository, title: format("Linked Repo %02d", i), project_proposal_id: proposal.id,
                 created_at: (i + 1).minutes.ago)
        end
      end

      it "lists 9 a page" do
        linked!(10)
        expect_pages_under("page", project_proposal_path(proposal), /Linked Repo \d+/, [9, 1])
      end

      it "shows no page links for a single page" do
        linked!(1)
        expect_no_links_to_page_two("page", project_proposal_path(proposal))
      end
    end

    describe "booking admin" do
      let(:admin) { create(:user, :admin) }
      let(:sub_space) { create(:sub_space) }

      def status(kind) = BookingStatus.find_by(name: kind.to_s.capitalize) || create(:booking_status, kind == :declined ? :rejected : kind)

      # +count+ bookings of +kind+ (:pending, :approved, :declined), still to come or already over, named
      # "<label> 00", "<label> 01", ... in the order the list shows them.
      def bookings!(count, kind, label:, over: false)
        Array.new(count) do |i|
          start = over ? (i + 3).days.ago : (i + 2).days.from_now
          create(:sub_space_booking, sub_space: sub_space, name: format("%s %02d", label, i), booking_status: status(kind),
                 start_time: start, end_time: start + 1.hour)
        end
      end

      before { sign_in(admin) }

      {
        pending_page: [:pending, "Soon Pending", false],
        approved_page: [:approved, "Soon Approved", false],
        declined_page: [:declined, "Soon Declined", false],
        old_pending_page: [:pending, "Past Pending", true],
        old_approved_page: [:approved, "Past Approved", true],
        old_declined_page: [:declined, "Past Declined", true],
      }.each do |key, (kind, label, over)|
        it "pages the #{label.downcase} list 15 a page on #{key}" do
          bookings!(16, kind, label: label, over: over)
          expect_pages_under(key.to_s, sub_space_booking_index_path, /#{label} \d+/, [15, 1])
        end
      end

      it "moves one list without moving the other" do
        bookings!(16, :pending, label: "Soon Pending")
        bookings!(16, :approved, label: "Soon Approved")
        get sub_space_booking_index_path, params: { approved_page: 2 }
        expect([names(/Soon Pending \d+/).size, names(/Soon Approved \d+/).size]).to eq([15, 1])
        get sub_space_booking_index_path, params: { pending_page: 2 }
        expect([names(/Soon Pending \d+/).size, names(/Soon Approved \d+/).size]).to eq([1, 15])
      end

      it "shows no page links for a single page" do
        bookings!(1, :pending, label: "Soon Pending")
        expect_no_links_to_page_two("pending_page", sub_space_booking_index_path)
      end
    end
  end

  # Rows that tie in a list's order (the same number of likes, the same start time) have a fixed order too, so
  # reading every page shows every row once: the newest first, or the oldest first where staff work through a list.
  describe "rows that tie in a list's order" do
    let(:admin) { create(:user, :admin) }

    # The names "Tied 00", "Tied 01", ... in the order the pages of +path+ show them.
    def names_on_pages(path, pages, key: "page", params: {})
      (1..pages).flat_map do |number|
        get path, params: params.merge(key => number)
        doc.text.scan(/Tied \d+/).uniq
      end
    end

    def tied(count) = Array.new(count) { |i| yield format("Tied %02d", i) }

    def oldest_first(count) = Array.new(count) { |i| format("Tied %02d", i) }

    def newest_first(count) = oldest_first(count).reverse

    describe "projects" do
      let(:member) { create(:user, :regular_user) }

      before do
        tied(26) do |title|
          repo = create(:repository, title: title, category: "Mobile")
          Equipment.create!(repository_id: repo.id, name: "Laser Cutter")
          Like.create!(user_id: member.id, repository_id: repo.id)
        end
        Repository.update_all(like: 1)
      end

      {
        "Explore" => -> { explore_path },
        "a category" => -> { category_path(slug: "mobile-development") },
        "a piece of equipment" => -> { equipment_path(slug: "laser-cutter") },
        "the liked projects" => -> { likes_user_path(member.username) }
      }.each do |list, path|
        it "shows each project once in #{list} sorted by likes" do
          sign_in(member)

          expect(names_on_pages(instance_exec(&path), 3, params: { sort: "most_likes" })).to eq(newest_first(26))
        end
      end
    end

    it "shows each kit once, those not yet delivered first and each group from the oldest" do
      member = create(:user, :regular_user)
      tied(42) do |title|
        create(:project_kit, user: member, delivered: title <= "Tied 20",
               proficient_project: create(:proficient_project, :with_kit, title: title))
      end
      sign_in(member)

      not_delivered, delivered = oldest_first(42).partition { |title| title > "Tied 20" }
      expect(names_on_pages(project_kits_path, 3)).to eq(not_delivered + delivered)
    end

    it "shows each of one person's badges once" do
      earner = create(:user, :regular_user)
      tied(22) do |name|
        training = create(:training, name_en: name, skill: create(:skill), has_badge: true)
        create(:certification, user: earner, training: training, level: "Beginner",
               training_session: create(:training_session, training: training, level: "Beginner"))
      end
      sign_in(admin)

      expect(names_on_pages(badges_path, 2)).to eq(newest_first(22))
    end

    it "shows each booking that starts at the same time once, the first asked for first" do
      pending_status = create(:booking_status, :pending)
      start = 3.days.from_now.change(hour: 10)
      tied(32) do |name|
        create(:sub_space_booking, name: name, booking_status: pending_status, start_time: start,
               end_time: start + 1.hour)
      end
      sign_in(admin)

      expect(names_on_pages(sub_space_booking_index_path, 3, key: "pending_page")).to eq(oldest_first(32))
    end

    it "shows each comment with the same number of votes once" do
      owner = create(:user, :regular_user)
      repo = create(:repository, owner: owner, users: [owner])
      tied(12) { |content| create(:comment, repository: repo, user: owner, content: content) }

      expect(names_on_pages(repository_path(owner.username, repo.slug), 3)).to eq(newest_first(12))
    end
  end
end
