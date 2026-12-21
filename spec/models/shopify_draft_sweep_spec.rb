# frozen_string_literal: true

require "rails_helper"

# ShopifyDraftSweep: the listing, age rule, kill switch and reporting every kind of draft sweep shares, run through
# the locker kind (LockerRental::DraftSweep). Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe ShopifyDraftSweep, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:kind) { LockerRental::DraftSweep }
  let!(:shopify) { stub_shopify_admin! }
  let(:tag) { LockerRental.draft_order_operating_tag }
  let(:rental) { create(:locker_rental, :await_payment) }
  let(:reports) { [] }

  around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

  before do
    allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
    allow(Rails.logger).to receive(:error)
  end

  def gid(number) = "gid://shopify/DraftOrder/#{number}"

  def node(id, owner = rental, created: 2.hours.ago)
    created = created&.iso8601 unless created.is_a?(String)
    { "id" => id, "status" => "OPEN", "tags" => [tag, "locker_rental:#{owner.id}"], "createdAt" => created }
  end

  def listing_calls = shopify.calls.select { |c| c[:query].include?("shopifyOpenDrafts") }

  def fetches = shopify.calls.count { |c| c[:query].include?("getDraftOrder") }

  # The advisory lock statement `pattern` raises `errors` in turn, one per run (the database boundary); a lock a failed
  # unlock left held is released afterwards. RSpec removes the stub at the end of the example.
  def failing_lock_statement(pattern, *errors)
    adapter = ActiveRecord::ConnectionAdapters::PostgreSQLAdapter
    allow_any_instance_of(adapter).to receive(:select_value).and_wrap_original do |original, sql, *args|
      raise errors.shift if sql.to_s.include?(pattern)

      original.call(sql, *args)
    end
    yield
  ensure
    release = pattern == "pg_advisory_unlock"
    ActiveRecord::Base.connection.exec_query("SELECT pg_advisory_unlock(#{kind::LOCK_KEY})") if release
  end

  def repeated_cursor_line = 'listing open drafts: the page cursor "abc" repeated, the listing is incomplete'

  def missing_cursor_line
    "listing open drafts: more pages follow but no page cursor was given, the listing is incomplete"
  end

  def summary = reports.find { |error, _| error.is_a?(described_class::Unresolved) }

  describe "the listing" do
    it "asks for PAGE_SIZE drafts a page, or the kind's own page size" do
      kind.run
      expect(listing_calls.last[:variables][:first]).to eq(50)

      stub_const("#{kind}::PAGE_SIZE", 7)
      kind.run
      expect(listing_calls.last[:variables][:first]).to eq(7)
    end

    it "reads every page up to the last one and reports nothing" do
      shopify.draft_pages = [[node(gid(1))], [node(gid(2))]]
      report = kind.run

      expect(listing_calls.map { |c| c[:variables][:after] }).to eq([nil, "page-1"])
      expect(report).to be_ok
      expect(shopify.deleted_ids).to eq([gid(1), gid(2)])
    end

    it "names a page that says there is more but gives a blank cursor, and still reconciles what it read" do
      shopify.draft_pages = [[node(gid(1))]]
      shopify.fixed_cursor = ""
      report = kind.run

      expect(listing_calls.size).to eq(1)
      expect(report.unresolved).to eq([missing_cursor_line])
      expect(report.unresolved_gids).to eq([])
      expect(shopify.deleted_ids).to eq([gid(1)])
    end

    it "names a page that says there is more but has no cursor at all, and still reconciles what it read" do
      shopify.draft_pages = [[node(gid(1))], [node(gid(2))]]
      allow(Payments::ShopifyAdapter::DraftOrders).to receive(:payable_page).and_wrap_original do |original, **args|
        original.call(**args).tap { |page| page["pageInfo"].delete("endCursor") }
      end
      report = kind.run

      expect(listing_calls.size).to eq(1)
      expect(report.unresolved).to eq([missing_cursor_line])
      expect(summary.last[:context][:unresolved]).to eq([missing_cursor_line])
      expect(report.unresolved_gids).to eq([])
      expect(shopify.deleted_ids).to eq([gid(1)])
    end

    # Shopify always sends hasNextPage as true or false when the query asks for it. Anything else is read as an
    # incomplete listing (named, read again next run), never as the last page.
    { "missing" => :missing, "nil" => nil, 'the string "true"' => "true", 'the string "false"' => "false", "1" => 1 }
      .each do |label, value|
        it "names a page whose hasNextPage is #{label} as incomplete, and still reconciles what it read" do
          shopify.draft_pages = [[node(gid(1))], [node(gid(2))]]
          allow(Payments::ShopifyAdapter::DraftOrders).to receive(:payable_page).and_wrap_original do |original, **args|
            original.call(**args).tap do |page|
              value == :missing ? page["pageInfo"].delete("hasNextPage") : page["pageInfo"]["hasNextPage"] = value
            end
          end
          line = "listing open drafts: the page info does not say whether more pages follow " \
                 "(hasNextPage: #{value == :missing ? 'nil' : value.inspect}), the listing is incomplete"
          report = kind.run

          expect(listing_calls.size).to eq(1)
          expect(report.unresolved).to eq([line])
          expect(summary.last[:context][:unresolved]).to eq([line])
          expect(shopify.deleted_ids).to eq([gid(1)])
        end
      end

    it "names a repeated cursor and still reconciles each draft it read once" do
      shopify.draft_pages = [[node(gid(1))]]
      shopify.fixed_cursor = "abc"
      report = kind.run

      expect(report.unresolved).to eq([repeated_cursor_line])
      expect(shopify.deleted_ids).to eq([gid(1)])
    end

    it "reconciles the drafts of the pages it read before MAX_PAGES ran out" do
      stub_const("#{kind}::MAX_PAGES", 1)
      shopify.draft_pages = [[node(gid(1))], [node(gid(2))]]
      report = kind.run

      expect(report.unresolved).to eq(["listing open drafts: more than 1 pages, the listing is incomplete"])
      expect(shopify.deleted_ids).to eq([gid(1)])
    end

    it "reconciles the drafts of the pages it read before a page failed, and says and logs why it stopped" do
      shopify.draft_pages = [[node(gid(1))], [node(gid(2))]]
      shopify.on_query = lambda do |query, variables|
        raise "Shopify is down" if query.include?("shopifyOpenDrafts") && variables[:after] == "page-1"
      end
      report = kind.run

      expect(report.unresolved).to eq(["listing open drafts (RuntimeError): Shopify is down"])
      expect(shopify.deleted_ids).to eq([gid(1)])
      expect(Rails.logger).to have_received(:error)
        .with("[LockerRental::DraftSweep] listing failed: RuntimeError: Shopify is down")
    end

    it "counts each marked draft without an id as unmarked, and never fetches it" do
      shopify.draft_pages = [[node(""), node(""), node(nil), node(gid(1))]]
      report = kind.run

      expect(report.counts).to include(unmarked: 3, deleted: 1)
      expect(fetches).to eq(1)
    end
  end

  describe "the age a kind requires" do
    it "takes a draft exactly MIN_AGE old, never a second younger" do
      shopify.draft_pages = [[node(gid(1), created: 1.hour.ago),
                              node(gid(2), created: 1.hour.ago + 1.second)]]
      kind.run

      expect(shopify.deleted_ids).to eq([gid(1)])
    end

    it "leaves a draft whose creation time cannot be read, and the run is still ok" do
      shopify.draft_pages = [[node(gid(1), created: "not a time")]]
      report = kind.run

      expect(shopify.deleted_ids).to be_empty
      expect(report).to be_ok
    end
  end

  describe "a draft that fails" do
    it "is listed with its record and reason, and its error is reported once with the record's id and logged" do
      shopify.draft_pages = [[node(gid(1))]]
      allow(LockerRental).to receive(:reconcile_orphan_draft!).and_raise(ArgumentError, "boom")
      report = kind.run

      expect(report.unresolved).to eq(["#{gid(1)} of locker rental ##{rental.id} (unexpected): boom"])
      error = reports.find { |e, _| e.is_a?(ArgumentError) }
      expect(error.last).to eq(handled: true,
                               context: { draft_order_id: gid(1), locker_rental_id: rental.id, occurrences: 1,
                                          where: "LockerRental::DraftSweep#reconcile" })
      expect(Rails.logger).to have_received(:error).with("[LockerRental::DraftSweep] #{gid(1)}: ArgumentError: boom")
    end

    it "stops the run when the database connection is lost or cannot be had, the rest unexamined" do
      second = create(:locker_rental, :await_payment)
      shopify.draft_pages = [[node(gid(1)), node(gid(2), second)]]
      shopify.on_query = lambda do |query, _variables|
        raise ActiveRecord::ConnectionTimeoutError, "no connection" if query.include?("getDraftOrder")
      end
      report = kind.run

      expect(report.unresolved).to eq(["1 draft(s) not examined, a database error stopped the run " \
                                       "(ActiveRecord::ConnectionTimeoutError)",
                                       "#{gid(1)} of locker rental ##{rental.id} (unexpected): no connection"])
      expect(fetches).to eq(1)
    end

    it "reports a deadlock with the record's id" do
      shopify.draft_pages = [[node(gid(1))]]
      shopify.on_query = lambda do |query, _variables|
        raise ActiveRecord::Deadlocked, "deadlock" if query.include?("getDraftOrder")
      end
      report = kind.run

      expect(report.unresolved).to eq(["#{gid(1)} of locker rental ##{rental.id} (deadlock): deadlock"])
      error = reports.find { |e, _| e.is_a?(ActiveRecord::Deadlocked) }
      expect(error.last[:context]).to include(draft_order_id: gid(1), locker_rental_id: rental.id)
    end
  end

  describe "the run's summary report" do
    it "is a handled report with the counts and at most the kind's REPORTED_LIMIT lines and drafts" do
      stub_const("#{kind}::REPORTED_LIMIT", 1)
      other = create(:locker_rental, :await_payment)
      shopify.draft_pages = [[node(gid(1)), node(gid(2), other)]]
      shopify.delete_user_errors = [{ "field" => "id", "message" => "locked" }]
      kind.run

      expect(summary.first.message).to eq(kind::SUMMARY_MESSAGE)
      expect(summary.last).to eq(handled: true, context: {
                                   unresolved_count: 2, unresolved_total: 2, unresolved_draft_order_ids: [gid(1)],
                                   unresolved: ["#{gid(1)} of locker rental ##{rental.id} (draft_not_voidable): " \
                                                "Shopify did not delete the draft order: 1 user error(s) on id"],
                                   counts: { kept: 0, deleted: 0, cleared: 0, unmarked: 0 },
                                   where: "LockerRental::DraftSweep#run"
                                 })
    end

    it "logs each report the tracker cannot take, naming the step" do
      allow(Rails.error).to receive(:report).and_raise("tracker down")
      shopify.draft_pages = [[node(gid(1))]]
      allow(LockerRental).to receive(:reconcile_orphan_draft!).and_raise(ArgumentError, "boom")
      kind.run

      %w[report_errors report_once].each do |step|
        expect(Rails.logger).to have_received(:error)
          .with("[LockerRental::DraftSweep] could not report #{step}: RuntimeError")
      end
    end
  end

  describe "a run that is aborted" do
    it "says why when the sweep lock cannot be taken, with the error's message, or its class when it has none" do
      report, blank = failing_lock_statement("pg_try_advisory_lock", ActiveRecord::ConnectionFailed.new("down"),
                                             ActiveRecord::ConnectionFailed.new("")) { [kind.run, kind.run] }
      expect(report.unresolved).to eq(["aborted: ActiveRecord::ConnectionFailed: down"])
      expect(report.unresolved_gids).to be_empty

      expect(blank.unresolved).to eq(["aborted: ActiveRecord::ConnectionFailed"])
    end

    it "leaves no draft unexamined after the kill switch when the unlock then fails, the abort first" do
      shopify.draft_pages = [[node(gid(1)), node(gid(2), create(:locker_rental, :await_payment))]]
      report = failing_lock_statement("pg_advisory_unlock", ActiveRecord::ConnectionFailed.new("gone")) do
        kind.run(max_deletes: 1)
      end

      expect(report.unresolved).to eq(["aborted: ActiveRecord::ConnectionFailed: gone",
                                       "2 orphan draft(s) found, more than the cap of 1: NOTHING was deleted. " \
                                       "Check that this is the right database, then rerun with an explicit cap " \
                                       "(LockerRental::DraftSweep.run(max_deletes: 2))"])
      expect(report.unresolved_gids).to be_empty
      expect(shopify.deleted_ids).to be_empty
    end

    it "keeps the database stop line once, after the abort, when the unlock then fails" do
      shopify.draft_pages = [[node(gid(1)), node(gid(2), create(:locker_rental, :await_payment))]]
      shopify.on_query = lambda do |query, _variables|
        raise ActiveRecord::ConnectionFailed, "lost" if query.include?("getDraftOrder")
      end
      report = failing_lock_statement("pg_advisory_unlock", ActiveRecord::ConnectionFailed.new("gone")) { kind.run }

      expect(report.unresolved).to eq(["aborted: ActiveRecord::ConnectionFailed: gone",
                                       "1 draft(s) not examined, a database error stopped the run " \
                                       "(ActiveRecord::ConnectionFailed)",
                                       "#{gid(1)} of locker rental ##{rental.id} (unexpected): lost"])
      expect(report.unresolved_gids).to eq([gid(1), gid(2)])
    end

    it "tells an Interrupt first with its message, logs it, reports a failed unlock by its step, and lets it through" do
      allow(Rails.logger).to receive(:warn)
      shopify.draft_pages = [[node(gid(1))]]
      shopify.fixed_cursor = "abc"
      shopify.on_query = ->(query, _variables) { raise Interrupt, "stop" if query.include?("getDraftOrder") }

      failing_lock_statement("pg_advisory_unlock", ActiveRecord::ConnectionFailed.new("gone")) do
        expect { kind.run }.to raise_error(Interrupt)
      end
      expect(summary.last[:context][:unresolved])
        .to eq(["interrupted: Interrupt: stop", repeated_cursor_line, "1 draft(s) not examined, the run was aborted"])
      expect(Rails.logger).to have_received(:warn).with("[LockerRental::DraftSweep] interrupted: Interrupt: stop")
      unlock = reports.find { |e, _| e.is_a?(ActiveRecord::ConnectionFailed) }
      expect(unlock.last).to eq(handled: true, context: { where: "LockerRental::DraftSweep#run", step: "unlock" })
    end
  end
end
