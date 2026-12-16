# frozen_string_literal: true

require "rails_helper"

# The read-only audit of past paid Shopify orders, with Shopify stubbed at the HTTP boundary (WebMock, the real
# client): each tracked kind, recorded and not recorded, and a run that writes nothing.
RSpec.describe ShopOrderAudit do
  include ActiveSupport::Testing::TimeHelpers
  include JobOrderSpecHelpers

  let(:paid_at) { Time.zone.parse("2025-10-02 15:00") }
  let(:cc_product) { Payments::ShopifyAdapter::Order::CC_PRODUCT_ID }
  # A four-month term (MembershipTier#duration is in days).
  let(:tier) { create(:membership_tier, title_en: "Semester", title_fr: "Session", duration: 120) }
  let(:buyer) { create(:user) }
  let(:pauses) { [] }

  before do
    prime_shopify_context!
    seed_job_statuses!
  end

  after { travel_back }

  # A listed order node; `kind` adds the operating tag, `tags` more tags, `meta` makerepo metafields.
  def order(id, kind: nil, tags: [], meta: {}, email: buyer.email, items: [{ "title" => "Item", "quantity" => 1 }], at: paid_at)
    {
      "id" => "gid://shopify/Order/#{id}", "legacyResourceId" => id.to_s, "name" => "#R#{id}",
      "processedAt" => at.iso8601, "email" => email, "currencyCode" => "CAD",
      "tags" => (kind ? ["makerepo_test_#{kind}"] : []) + tags,
      "totalPriceSet" => { "shopMoney" => { "amount" => "30.00" } },
      "lineItems" => { "nodes" => items.map { |i| i.merge("product" => i["product"]) } },
      "metafields" => { "nodes" => meta.map { |k, v| { "namespace" => "makerepo", "key" => k, "value" => v.to_s } } }
    }
  end

  def cc_items(*quantities) = quantities.map { |q| { "title" => "CC", "quantity" => q, "product" => { "legacyResourceId" => cc_product.to_s } } }

  # Answers the paid order listing with `pages` (arrays of nodes), each page after the cursor of the one before.
  def list_pages(*pages, extensions: nil)
    @requests = []
    stub_request(:post, shopify_graphql_url).to_return do |req|
      body = JSON.parse(req.body)
      @requests << body
      index = body.dig("variables", "after").to_s.delete_prefix("p").to_i
      last = index == pages.size - 1
      page = { "nodes" => pages.fetch(index), "pageInfo" => { "hasNextPage" => !last, "endCursor" => last ? nil : "p#{index + 1}" } }
      { status: 200, headers: ShopifyHttpHelpers::JSON_HEADERS,
        body: { "data" => { "orders" => page }, "extensions" => extensions }.compact.to_json }
    end
  end

  # [the output without the "recorded" lines, the counts, the whole output].
  def run_audit(since: described_class::DEFAULT_SINCE)
    out = StringIO.new
    counts = described_class.run(since: since, out: out, pause: ->(s) { pauses << s })
    [out.string.lines.reject { |l| l.start_with?("recorded ") }.join, counts, out.string]
  end

  # A job order whose status history is `statuses`, oldest first.
  def job_order_in(*statuses)
    create(:job_order).tap do |job|
      statuses.each { |status| job.job_order_statuses.create!(job_status: JobStatus.public_send(status), user: job.user) }
    end
  end

  def at_order_time(&) = travel_to(paid_at + 5.minutes, &)

  # The ids of the orders the output lists as not recorded (lines "#R<id> order <id> ..."). Matching the line start
  # keeps a record id in a line's text ("job order 7 ...") from reading as order 7.
  def unrecorded_ids(out) = out.lines.filter_map { |line| line[/\A#R\d+ order (\d+) /, 1]&.to_i }

  describe "memberships" do
    it "counts a referenced membership that is paid or was revoked, and lists one still pending or unknown" do
      paid, revoked, pending = %w[paid revoked pending].map { |s| at_order_time { create(:membership, status: s) } }
      list_pages([order(1, kind: "membership", meta: { "membership_db_reference" => paid.id }),
                  order(2, kind: "membership", meta: { "membership_db_reference" => revoked.id }),
                  order(3, kind: "membership", meta: { "membership_db_reference" => pending.id }),
                  order(4, kind: "membership", meta: { "membership_db_reference" => 999_999 })])

      out, counts = run_audit

      expect(out).to include("#R3 order 3 membership 2025-10-02 30.00: membership #{pending.id} (pending; reference from " \
                             "the order metafield); inbox none")
      expect(out).to include("#R4 order 4 membership 2025-10-02 30.00: membership 999999 (not found; reference from the order metafield)")
      expect(unrecorded_ids(out)).to eq([3, 4])
      expect(counts["membership"]).to eq(checked: 4, unrecorded: 2, membership_reference: 2)
    end

    it "without a reference, pairs the customer's paid membership of the tier with the order, whenever it was made" do
      granted = create(:user)
      # A pending checkout marked paid later keeps its old created_at: it still pairs.
      create(:membership, user: granted, membership_tier: tier, status: "paid", created_at: paid_at - 40.days)
      list_pages([order(1, kind: "membership", email: granted.email, items: [{ "title" => "semester" }]),
                  order(2, kind: "membership", items: [{ "title" => "Session" }]),
                  order(3, kind: "membership", items: [{ "title" => "Merch" }]),
                  order(4, kind: "membership", email: "nobody@example.test", items: [{ "title" => "Semester" }]),
                  order(5, kind: "membership", email: nil, items: [{ "title" => "Semester" }]),
                  order(6, kind: "membership", items: [])])

      out, counts = run_audit

      expect(unrecorded_ids(out)).not_to include(1)
      expect(out).to include("order 2 membership 2025-10-02 30.00: no reference on the order, user #{buyer.id}, " \
                             "no unpaired paid membership of tier #{tier.id}")
      expect(out).to include("order 3 membership 2025-10-02 30.00: no reference on the order, user #{buyer.id}, no line item names a tier")
      expect(out).to include("order 4 membership 2025-10-02 30.00: no reference on the order, customer has no account")
      expect(out).to include("order 5 membership 2025-10-02 30.00: no reference on the order, no customer email")
      expect(out).to include("order 6 membership 2025-10-02 30.00: no line items")
      expect(counts["membership"]).to eq(checked: 6, unrecorded: 5, membership_of_tier: 1)
    end

    it "pairs a later renewal's membership with the renewal, not with an earlier order that has none" do
      renewal_at = paid_at + 4.months
      travel_to(renewal_at + 5.minutes) { create(:membership, user: buyer, membership_tier: tier, status: "paid") }
      list_pages([order(1, kind: "membership", items: [{ "title" => "Semester" }]),
                  order(2, kind: "membership", items: [{ "title" => "Semester" }], at: renewal_at)])

      out, counts = run_audit

      expect(out).to include("order 1 membership 2025-10-02 30.00: no reference on the order")
      expect(unrecorded_ids(out)).not_to include(2)
      expect(counts["membership"]).to include(checked: 2, unrecorded: 1)
    end

    it "never pairs an order without a reference with a membership older than one term before the audit's start" do
      # A 2024 membership of the tier cannot stand for a missed 2025 renewal.
      create(:membership, user: buyer, membership_tier: tier, status: "paid", created_at: Time.zone.parse("2024-09-05"))
      create(:membership, user: buyer, membership_tier: tier, status: "paid",
                          created_at: described_class::DEFAULT_SINCE.in_time_zone - 121.days)
      list_pages([order(1, kind: "membership", items: [{ "title" => "Semester" }])])

      out, counts = run_audit

      expect(out).to include("order 1 membership 2025-10-02 30.00: no reference on the order, user #{buyer.id}, no unpaired")
      expect(counts["membership"]).to eq(checked: 1, unrecorded: 1)
    end

    it "pairs a checkout made within one term before the audit's start" do
      made = create(:membership, user: buyer, membership_tier: tier, status: "paid",
                                 created_at: described_class::DEFAULT_SINCE.in_time_zone - 119.days)
      list_pages([order(1, kind: "membership", items: [{ "title" => "Semester" }])])

      out, counts, all = run_audit

      expect(unrecorded_ids(out)).not_to include(1)
      expect(all).to include("recorded #R1 order 1 membership 2025-10-02 30.00: membership #{made.id} (membership of tier)")
      expect(counts["membership"]).to eq(checked: 1, membership_of_tier: 1)
    end

    it "never pairs an order without a reference with a membership another order references" do
      referenced = at_order_time { create(:membership, user: buyer, membership_tier: tier, status: "paid") }
      list_pages([order(1, kind: "membership", items: [{ "title" => "Semester" }]),
                  order(2, kind: "membership", meta: { "membership_db_reference" => referenced.id }, at: paid_at + 1.day)])

      out, = run_audit

      expect(out).to include("order 1 membership 2025-10-02 30.00: no reference on the order, user #{buyer.id}, no unpaired")
      expect(unrecorded_ids(out)).not_to include(2)
    end
  end

  describe "lockers" do
    it "counts a payment row of the order, or the paid_at of a rental that has no payment rows, and says which" do
      legacy = create(:locker_rental, :active, paid_at: paid_at)
      unpaid = create(:locker_rental, :await_payment)
      paid_for_other = create(:locker_payment, shopify_order_id: "1").locker_rental
      paid_for_other.update_columns(paid_at: paid_at)
      list_pages([order(1, kind: "locker", meta: { "locker_db_reference" => unpaid.id }),
                  order(2, kind: "locker", meta: { "locker_db_reference" => legacy.id }),
                  order(3, kind: "locker", tags: ["locker_rental:#{unpaid.id}"]),
                  order(4, kind: "locker", meta: { "locker_db_reference" => 999_999 }),
                  order(5, kind: "locker"),
                  order(6, kind: "locker", meta: { "locker_db_reference" => paid_for_other.id })])

      out, counts = run_audit

      expect(unrecorded_ids(out)).not_to include(1, 2)
      expect(out).to include("order 3 locker 2025-10-02 30.00: locker rental #{unpaid.id} (no payment row, no paid_at; " \
                             "reference from the marker tag)")
      expect(out).to include("order 4 locker 2025-10-02 30.00: locker rental 999999 (not found; reference from the order metafield)")
      expect(out).to include("order 5 locker 2025-10-02 30.00: no locker rental reference")
      expect(out).to include("order 6 locker 2025-10-02 30.00: locker rental #{paid_for_other.id} (payment rows for other " \
                             "orders only; reference from the order metafield)")
      expect(counts["locker"]).to eq(checked: 6, unrecorded: 4, payment_row: 1, rental_paid_at: 1)
    end
  end

  describe "CC Money" do
    it "pairs one CC row per line item with the buyer's order closest in time, and labels every line best-effort" do
      claimer = "claim@example.test"
      at_order_time do
        create(:cc_money, user: buyer, cc: 20)
        create(:cc_money, user: nil, linked: false, purchaser_email: claimer, cc: 10)
        create(:cc_money, :with_volunteer_task, user: buyer, cc: 30)
      end
      list_pages([order(1, items: cc_items(2)), order(2, items: cc_items(2), at: paid_at + 1.hour),
                  order(3, email: claimer, items: cc_items(1)), order(4, items: [{ "title" => "Sticker", "quantity" => 1 }] + cc_items(3)),
                  order(5, email: nil, items: cc_items(1)), order(6, email: "other@example.test", items: cc_items(1))])

      out, counts = run_audit

      expect(unrecorded_ids(out)).not_to include(1, 3)
      expect(out).to include("order 2 cc_money 2025-10-02 30.00: user #{buyer.id}: no CC row of 20; inbox none " \
                             "(best-effort match, check by hand)")
      expect(out).to include("order 4 cc_money 2025-10-02 30.00: user #{buyer.id}: no CC row of 30")
      expect(out).to include("order 5 cc_money 2025-10-02 30.00: no customer email")
      expect(out).to include("order 6 cc_money 2025-10-02 30.00: buyer without an account: no CC row of 10")
      expect(out.lines.grep(/ cc_money /)).to all(end_with("(best-effort match, check by hand)\n"))
      expect(counts["cc_money"]).to eq(checked: 6, unrecorded: 4, cc_row: 2)
    end

    it "gives a row to the closer of two orders, not to the older one" do
      later = paid_at + 2.days
      travel_to(later + 1.minute) { create(:cc_money, user: buyer, cc: 10) }
      list_pages([order(1, items: cc_items(1)), order(2, items: cc_items(1), at: later)])

      out, = run_audit

      expect(out).to include("order 1 cc_money 2025-10-02 30.00: user #{buyer.id}: no CC row of 10")
      expect(unrecorded_ids(out)).not_to include(2)
    end

    it "counts rows from a day before to seven days after the order, the edges included, and none after" do
      create(:cc_money, user: buyer, cc: 10, created_at: paid_at - 1.day)
      create(:cc_money, user: buyer, cc: 20, created_at: paid_at + 7.days)
      create(:cc_money, user: buyer, cc: 30, created_at: paid_at + 7.days + 1.second)
      create(:cc_money, user: buyer, cc: 40, created_at: paid_at - 1.day - 1.second)
      list_pages([order(1, items: cc_items(1, 2, 3, 4))])

      out, = run_audit

      expect(out).to include("order 1 cc_money 2025-10-02 30.00: user #{buyer.id}: no CC row of 30, 40")
    end
  end

  describe "job orders" do
    it "counts a job order that was ever Paid or Picked-Up, and lists one never paid, with its status now" do
      paid = job_order_in(:paid)
      picked = job_order_in(:paid, :picked_up)
      moved_on = job_order_in(:paid, :completed)
      done = job_order_in(:completed)
      bare = job_order_in
      list_pages([order(1, kind: "job_order", tags: ["job_order:#{paid.id}"]),
                  order(2, kind: "job_order", tags: ["job_order:#{picked.id}"]),
                  order(3, kind: "job_order", tags: ["job_order:#{done.id}"]),
                  order(4, kind: "job_order", tags: ["job_order:#{bare.id}"]),
                  order(5, kind: "job_order", tags: ["job_order:999999"]),
                  order(6, kind: "job_order"),
                  order(7, kind: "job_order", tags: ["job_order:#{moved_on.id}"])])

      out, counts = run_audit

      expect(unrecorded_ids(out)).to eq([3, 4, 5, 6])
      expect(out).to include("order 3 job_order 2025-10-02 30.00: job order #{done.id} (never Paid; now #{JobStatus.completed.name})")
      expect(out).to include("order 4 job_order 2025-10-02 30.00: job order #{bare.id} (never Paid; now no status)")
      expect(out).to include("order 5 job_order 2025-10-02 30.00: job order 999999 (not found)")
      expect(out).to include("order 6 job_order 2025-10-02 30.00: no job order marker")
      expect(counts["job_order"]).to eq(checked: 7, unrecorded: 4, paid_status_history: 3)
    end
  end

  describe "a run" do
    it "pages through every order, waits as Shopify's cost answer says, and prints the scope, dates and counts" do
      cost = { "cost" => { "requestedQueryCost" => 200, "throttleStatus" => { "currentlyAvailable" => 100, "restoreRate" => 50 } } }
      list_pages([order(1, kind: "locker")], [order(2, at: paid_at + 3.days), order(3, kind: "job_order")], extensions: cost)

      out, = run_audit(since: Date.new(2025, 10, 1))

      expect(@requests.map { |r| r.dig("variables", "after") }).to eq([nil, "p1"])
      expect(@requests.map { |r| r.dig("variables", "query") }.uniq)
        .to eq(["(financial_status:paid OR financial_status:partially_refunded) processed_at:>='2025-10-01T04:00:00Z'"])
      expect(pauses).to eq([2.0])
      expect(out.lines.first).to eq("paid and partially refunded orders processed since 2025-10-01 (cash orders fulfilled " \
                                    "without being marked paid are not listed; check those in Shopify)\n")
      expect(out.lines.last(5)).to eq(["3 orders listed, 2025-10-02 to 2025-10-05:\n", "  locker: 1 checked, 1 not recorded\n",
                                       "  membership: 0 checked, 0 not recorded\n", "  job_order: 1 checked, 1 not recorded\n",
                                       "  cc_money: 0 checked, 0 not recorded\n"])
    end

    it "prints every recorded kind with the id of the record it was paired with" do
      membership = at_order_time { create(:membership, status: "paid") }
      payment = create(:locker_payment, shopify_order_id: "2")
      legacy = create(:locker_rental, :active, paid_at: paid_at)
      cc = at_order_time { create(:cc_money, user: buyer, cc: 10) }
      job = job_order_in(:paid)
      list_pages([order(1, kind: "membership", meta: { "membership_db_reference" => membership.id }),
                  order(2, kind: "locker"), order(3, kind: "locker", meta: { "locker_db_reference" => legacy.id }),
                  order(4, items: cc_items(1)), order(5, kind: "job_order", tags: ["job_order:#{job.id}"])])

      _missing, _counts, all = run_audit

      expect(all).to include(
        "recorded #R1 order 1 membership 2025-10-02 30.00: membership #{membership.id} (paid) (membership reference)\n",
        "recorded #R2 order 2 locker 2025-10-02 30.00: locker payment #{payment.id} (payment row)\n",
        "recorded #R3 order 3 locker 2025-10-02 30.00: locker rental #{legacy.id} (no payment rows) (rental paid at)\n",
        "recorded #R4 order 4 cc_money 2025-10-02 30.00: CC rows #{cc.id} (cc row) (best-effort match, check by hand)\n",
        "recorded #R5 order 5 job_order 2025-10-02 30.00: job order #{job.id}, status row " \
        "#{job.job_order_statuses.first.id} (paid status history)\n"
      )
    end

    it "stops with the error, printing no counts, when a page's page info is not an object" do
      stub_request(:post, shopify_graphql_url).to_return(
        status: 200, headers: ShopifyHttpHelpers::JSON_HEADERS,
        body: { "data" => { "orders" => { "nodes" => [order(1, kind: "locker")], "pageInfo" => [] } } }.to_json
      )
      out = StringIO.new

      expect { described_class.run(out: out, pause: ->(_) {}) }
        .to raise_error(RuntimeError, "Shopify gave no page info saying whether more paid orders follow (Array)")
      expect(out.string).not_to include("orders listed")
    end

    it "says when Shopify listed no orders" do
      list_pages([])

      out, = run_audit

      expect(out).to include("no orders listed:\n")
    end

    it "does not wait when the budget covers the next page, nor after the last one" do
      list_pages([order(1)], [order(2)])

      run_audit

      expect(@requests.size).to eq(2)
      expect(pauses).to be_empty
    end

    it "names the inbox row of an order the inbox stored, and prints no email" do
      ProcessedOrder.create!(provider: "shopify", provider_ref: "7", topic: "orders/paid", payload: {}, status: "failed")
      list_pages([order(7, kind: "locker"), order(8, kind: "locker").merge("totalPriceSet" => nil)])

      out, = run_audit

      expect(out).to include("order 7 locker 2025-10-02 30.00: no locker rental reference; inbox failed")
      expect(out).to include("order 8 locker 2025-10-02 no amount: no locker rental reference; inbox none")
      expect(out).not_to include(buyer.email)
    end

    it "writes nothing to the database, sends Shopify only the listing query, and prints the same twice" do
      pending = at_order_time { create(:membership, status: "pending") }
      unpaid = create(:locker_rental, :await_payment)
      job = job_order_in(:completed)
      list_pages([order(1, kind: "membership", meta: { "membership_db_reference" => pending.id }),
                  order(2, kind: "locker", meta: { "locker_db_reference" => unpaid.id }),
                  order(3, items: cc_items(1)), order(4, kind: "job_order", tags: ["job_order:#{job.id}"])])
      tables = [Membership, LockerRental, LockerPayment, CcMoney, JobOrder, JobOrderStatus, ProcessedOrder, User]
      before = tables.to_h { |t| [t.name, t.count] }
      snapshot = -> { [pending.reload.attributes, unpaid.reload.attributes] }
      rows = snapshot.call

      first, = run_audit
      second, = run_audit

      expect(first).to eq(second)
      expect(first.lines.count { |l| l.include?(" order ") }).to eq(4)
      expect(tables.to_h { |t| [t.name, t.count] }).to eq(before)
      expect(snapshot.call).to eq(rows)
      expect(@requests.map { |r| r["query"] }).to all(include("query paidOrdersSince")).and all(satisfy { |q| !q.include?("mutation") })
    end

    it "refuses a write made during the run" do
      list_pages([order(1, kind: "locker")])
      allow_any_instance_of(ShopOrderAudit::Records).to receive(:locker) { CcMoney.create!(user: buyer, cc: 1) } # rubocop:disable RSpec/AnyInstance -- the locker is looked up on an instance the audit builds itself

      expect { run_audit }.to raise_error(ActiveRecord::ReadOnlyError)
      expect(CcMoney.count).to eq(0)
    end
  end

  describe "membership pairing" do
    def semester_order(id, at: paid_at, **opts)
      order(id, kind: "membership", items: [{ "title" => "Semester" }], at: at, **opts)
    end

    def unpaired_line(id)
      "order #{id} membership 2025-10-02 30.00: no reference on the order, user #{buyer.id}, no unpaired"
    end

    def recorded_line(all, id) = all.lines.find { |l| l.start_with?("recorded #R#{id} ") }

    it "pairs each of two tier lines of one order with its own membership" do
      first, second = [5, 6].map do |minutes|
        travel_to(paid_at + minutes.minutes) { create(:membership, user: buyer, membership_tier: tier, status: "paid") }
      end
      list_pages([order(1, kind: "membership", items: [{ "title" => "Semester" }, { "title" => "Semester" }])])

      _out, counts, all = run_audit

      expect(recorded_line(all, 1)).to eq("recorded #R1 order 1 membership 2025-10-02 30.00: membership " \
                                          "#{first.id}, #{second.id} (membership of tier)\n")
      expect(counts["membership"]).to eq(checked: 1, membership_of_tier: 1)
    end

    it "pairs a membership made after one order with that order, not with a later one it was made before" do
      made = travel_to(paid_at + 1.day) { create(:membership, user: buyer, membership_tier: tier, status: "paid") }
      list_pages([semester_order(1), semester_order(2, at: paid_at + 10.days)])

      out, _counts, all = run_audit

      expect(recorded_line(all, 1)).to include("membership #{made.id} (membership of tier)")
      expect(out).to include("order 2 membership 2025-10-12 30.00: no reference on the order")
    end

    it "pairs only a paid or revoked membership of the buyer, of the line's tier" do
      other_tier = create(:membership_tier, title_en: "Day", title_fr: "Jour", duration: 120)
      at_order_time do
        create(:membership, user: buyer, membership_tier: tier, status: "pending")
        create(:membership, user: buyer, membership_tier: other_tier, status: "paid")
        create(:membership, user: create(:user), membership_tier: tier, status: "paid")
      end
      list_pages([semester_order(1)])

      out, counts = run_audit

      expect(out).to include(unpaired_line(1))
      expect(counts["membership"]).to eq(checked: 1, unrecorded: 1)
    end

    it "pairs a revoked membership too" do
      revoked = at_order_time { create(:membership, user: buyer, membership_tier: tier, status: "revoked") }
      list_pages([semester_order(1)])

      _out, _counts, all = run_audit

      expect(recorded_line(all, 1)).to include("membership #{revoked.id} (membership of tier)")
    end

    it "never lets an order that is not for a membership take the buyer's membership" do
      made = at_order_time { create(:membership, user: buyer, membership_tier: tier, status: "paid") }
      list_pages([order(1, kind: "locker", items: [{ "title" => "Semester" }]), semester_order(2, at: paid_at + 1.day)])

      _out, _counts, all = run_audit

      expect(recorded_line(all, 2)).to include("membership #{made.id} (membership of tier)")
    end

    it "never lets an order that names its membership take another membership of the buyer" do
      named = create(:membership, user: buyer, membership_tier: tier, status: "paid", created_at: paid_at - 30.days)
      made = at_order_time { create(:membership, user: buyer, membership_tier: tier, status: "paid") }
      list_pages([semester_order(1, meta: { "membership_db_reference" => named.id }),
                  semester_order(2, at: paid_at + 1.day)])

      _out, _counts, all = run_audit

      expect(recorded_line(all, 2)).to include("membership #{made.id} (membership of tier)")
    end

    it "holds back only the memberships that membership orders name" do
      made = at_order_time { create(:membership, user: buyer, membership_tier: tier, status: "paid") }
      list_pages([order(1, kind: "locker", meta: { "membership_db_reference" => made.id }), semester_order(2)])

      _out, _counts, all = run_audit

      expect(recorded_line(all, 2)).to include("membership #{made.id} (membership of tier)")
    end

    it "counts the term before the audit's start from midnight Ottawa time" do
      start = described_class::DEFAULT_SINCE.in_time_zone
      create(:membership, user: buyer, membership_tier: tier, status: "paid", created_at: start - 120.days - 2.hours)
      list_pages([semester_order(1)])

      out, = run_audit

      expect(out).to include(unpaired_line(1))
    end
  end

  describe "CC Money pairing" do
    def recorded_line(all, id) = all.lines.find { |l| l.start_with?("recorded #R#{id} ") }

    it "pairs one row per line and lists them in line order" do
      ten, twenty = at_order_time { [create(:cc_money, user: buyer, cc: 10), create(:cc_money, user: buyer, cc: 20)] }
      list_pages([order(1, items: cc_items(2, 1))])

      _out, _counts, all = run_audit

      expect(recorded_line(all, 1)).to include("CC rows #{twenty.id}, #{ten.id} (cc row)")
    end

    it "pairs a line with the closer of two rows of the same amount" do
      travel_to(paid_at + 3.days) { create(:cc_money, user: buyer, cc: 10) }
      near = travel_to(paid_at + 1.hour) { create(:cc_money, user: buyer, cc: 10) }
      list_pages([order(1, items: cc_items(1))])

      _out, _counts, all = run_audit

      expect(recorded_line(all, 1)).to include("CC rows #{near.id} (cc row)")
    end

    it "pairs only a row of the line's amount" do
      at_order_time { create(:cc_money, user: buyer, cc: 10) }
      list_pages([order(1, items: cc_items(2))])

      out, = run_audit

      expect(out).to include("order 1 cc_money 2025-10-02 30.00: user #{buyer.id}: no CC row of 20")
    end

    it "never pairs CC Money a project or a shop order gave" do
      at_order_time do
        create(:cc_money, user: buyer, cc: 10, proficient_project: create(:proficient_project))
        create(:cc_money, user: buyer, cc: 10, order: create(:order))
      end
      list_pages([order(1, items: cc_items(1, 1))])

      out, = run_audit

      expect(out).to include("order 1 cc_money 2025-10-02 30.00: user #{buyer.id}: no CC row of 10, 10")
    end

    it "pairs an unclaimed row bought with the email of a buyer who has an account" do
      unclaimed = at_order_time { create(:cc_money, user: nil, linked: false, purchaser_email: buyer.email, cc: 10) }
      list_pages([order(1, items: cc_items(1))])

      _out, _counts, all = run_audit

      expect(recorded_line(all, 1)).to include("CC rows #{unclaimed.id} (cc row)")
    end

    it "matches the purchase email whatever the order's case and spacing" do
      unclaimed = at_order_time do
        create(:cc_money, user: nil, linked: false, purchaser_email: "claim@example.test", cc: 10)
      end
      list_pages([order(1, email: "  Claim@Example.TEST  ", items: cc_items(1))])

      _out, _counts, all = run_audit

      expect(recorded_line(all, 1)).to include("CC rows #{unclaimed.id} (cc row)")
    end

    it "never pairs another buyer's row" do
      at_order_time do
        create(:cc_money, user: create(:user), cc: 10)
        create(:cc_money, user: nil, linked: false, purchaser_email: "someone@example.test", cc: 10)
      end
      list_pages([order(1, items: cc_items(1)), order(2, email: "nobody@example.test", items: cc_items(1))])

      out, = run_audit

      expect(out).to include("order 1 cc_money 2025-10-02 30.00: user #{buyer.id}: no CC row of 10")
      expect(out).to include("order 2 cc_money 2025-10-02 30.00: buyer without an account: no CC row of 10")
    end

    it "reads a blank customer email as none" do
      list_pages([order(1, email: "", items: cc_items(1))])

      out, = run_audit

      expect(out).to include("order 1 cc_money 2025-10-02 30.00: no customer email")
    end
  end

  describe "order details" do
    it "counts a job order that was only ever Picked-Up" do
      job = job_order_in(:picked_up)
      list_pages([order(1, kind: "job_order", tags: ["job_order:#{job.id}"])])

      _out, counts = run_audit

      expect(counts["job_order"]).to eq(checked: 1, paid_status_history: 1)
    end

    it "reads each kind's own marker in an order for a locker and a job order" do
      job = job_order_in(:paid)
      rental = create(:locker_rental, :await_payment)
      list_pages([order(1, tags: ["makerepo_test_locker", "makerepo_test_job_order", "locker_rental:#{rental.id}",
                                  "job_order:#{job.id}"])])

      out, counts = run_audit

      expect(out).to include("order 1 locker 2025-10-02 30.00: locker rental #{rental.id} " \
                             "(no payment row, no paid_at; reference from the marker tag)")
      expect(counts["job_order"]).to eq(checked: 1, paid_status_history: 1)
    end

    it "reads only the makerepo metafield of the key, and a blank value as none" do
      rental = create(:locker_rental, :await_payment)
      decoy = { "namespace" => "custom", "key" => "locker_db_reference", "value" => "999999" }
      other = { "namespace" => "makerepo", "key" => "membership_db_reference", "value" => "888888" }
      first = order(1, kind: "locker", meta: { "locker_db_reference" => rental.id })
      first["metafields"]["nodes"].unshift(decoy, other)
      list_pages([first, order(2, kind: "locker", meta: { "locker_db_reference" => "" })])

      out, = run_audit

      expect(out).to include("order 1 locker 2025-10-02 30.00: locker rental #{rental.id} " \
                             "(no payment row, no paid_at; reference from the order metafield)")
      expect(out).to include("order 2 locker 2025-10-02 30.00: no locker rental reference")
    end

    it "names only this app's inbox row of the order" do
      ProcessedOrder.create!(provider: "other", provider_ref: "7", topic: "orders/paid", payload: {}, status: "failed")
      list_pages([order(7, kind: "locker")])

      out, = run_audit

      expect(out).to include("order 7 locker 2025-10-02 30.00: no locker rental reference; inbox none")
    end
  end

  describe "the printed counts" do
    it "names each rule that found a record, with its count" do
      legacy = create(:locker_rental, :active, paid_at: paid_at)
      create(:locker_payment, shopify_order_id: "1")
      list_pages([order(1, kind: "locker"), order(2, kind: "locker", meta: { "locker_db_reference" => legacy.id })])

      _out, _counts, all = run_audit

      expect(all).to include("  locker: 2 checked, 0 not recorded; recorded by payment row 1, rental paid at 1\n")
    end

    it "gives the earliest and latest dates of orders listed out of order" do
      list_pages([order(1, at: paid_at + 2.days), order(2), order(3, at: paid_at + 1.day)])

      _out, _counts, all = run_audit

      expect(all).to include("3 orders listed, 2025-10-02 to 2025-10-04:\n")
    end

    it "notes the best-effort match only on CC Money lines" do
      list_pages([order(1, kind: "locker")])

      out, = run_audit

      expect(out).to include("order 1 locker 2025-10-02 30.00: no locker rental reference; inbox none\n")
    end
  end

  describe ".run defaults" do
    it "lists the orders since 2025-09-01 on standard output" do
      list_pages([])

      expect { described_class.run(pause: ->(_) {}) }
        .to output(/\Apaid and partially refunded orders processed since 2025-09-01 /).to_stdout
    end

    it "waits between pages as long as Shopify's cost answer says" do
      throttle = { "currentlyAvailable" => 100, "restoreRate" => 20 }
      cost = { "cost" => { "requestedQueryCost" => 101, "throttleStatus" => throttle } }
      list_pages([order(1)], [order(2)], extensions: cost)
      allow(described_class).to receive(:sleep)

      described_class.run(out: StringIO.new)

      expect(described_class).to have_received(:sleep).with(0.05).once
    end

    it "does not wait when the budget covers the next page" do
      throttle = { "currentlyAvailable" => 1000, "restoreRate" => 50 }
      cost = { "cost" => { "requestedQueryCost" => 101, "throttleStatus" => throttle } }
      list_pages([order(1)], [order(2)], extensions: cost)
      allow(described_class).to receive(:sleep)

      described_class.run(out: StringIO.new)

      expect(described_class).not_to have_received(:sleep)
    end
  end

  describe ".since_from" do
    it "reads a YYYY-MM-DD date, defaults to 2025-09-01, and answers nil for anything else" do
      expect(described_class.since_from("2025-10-15")).to eq(Date.new(2025, 10, 15))
      expect(described_class.since_from(nil)).to eq(Date.new(2025, 9, 1))
      expect(described_class.since_from("")).to eq(Date.new(2025, 9, 1))
      expect(described_class.since_from("2025-13-40")).to be_nil
      expect(described_class.since_from("yesterday")).to be_nil
    end

    it "answers nil for other ISO 8601 spellings of a date" do
      expect(described_class.since_from("20251015")).to be_nil
      expect(described_class.since_from("2025-288")).to be_nil
    end
  end
end
