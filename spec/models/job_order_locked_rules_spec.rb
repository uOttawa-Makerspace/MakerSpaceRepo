# frozen_string_literal: true

require "rails_helper"

# The locked operations of a job order as their callers see them: the returned result, the saved rows, the Shopify
# calls (stubbed at the client), the mail and what is reported. The request specs pin the pages built on them.
RSpec.describe JobOrder, "locked operations", type: :model,
  mutant_expression: ["JobOrder.retire_stale_draft!",
    "JobOrder#retire_stale_draft!",
    "JobOrder#checkout_link",
    "JobOrder#serve_checkout_link",
    "JobOrder#current_draft_link",
    "JobOrder#locked_checkout_link",
    "JobOrder#checkout_link_under_lock",
    "JobOrder#service_price_refusal",
    "JobOrder#send_back_for_requote",
    "JobOrder#retire_unusable_draft",
    "JobOrder#create_draft_order_keeping_id",
    "JobOrder#locked_operation",
    "JobOrder#apply_owner_change!",
    "JobOrder#complete!"] do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::ErrorReporterAssertions
  include JobOrderSpecHelpers

  let(:draft_gid) { "gid://shopify/DraftOrder/9001" }
  let!(:shopify) { stub_shopify_admin!.tap { |fake| fake.invoice_url = "https://pay.example/inv-1" } }
  let(:owner) { create(:user, :regular_user, name: "Order Owner", email: "owner@example.com") }
  let(:staff) { create(:user, :staff, name: "Shop Staff", email: "staff@example.com") }

  before { seed_job_types! }

  def order_in(key, service_price: 0)
    make_job_order!(owner: owner, status_key: key).tap do |order|
      task = order.job_tasks.create!(title: "Bracket")
      task.create_job_task_quote!(price: 20, service_price: service_price, service_quantity: 0)
    end
  end

  def fresh(order) = described_class.find(order.id)

  def with_draft(order, fingerprint: :current)
    print = fingerprint == :current ? fresh(order).quote_fingerprint : fingerprint
    order.update_columns(shopify_draft_order_id: draft_gid, shopify_draft_order_fingerprint: print)
    fresh(order)
  end

  # A service on the task without a service price: nothing may be quoted or billed.
  def unprice!(order)
    task = order.job_tasks.sole
    task.update_columns(job_service_id: create(:job_service).id)
    task.job_task_quote.update_columns(service_price: nil)
    task
  end

  def calls
    shopify.calls.map { |call| call[:query][/draftOrderCreate|draftOrderDelete|getDraftOrder/] }
  end

  def statuses(order) = order.job_order_statuses.reload.map { |row| [row.job_status.name, row.user, row.reason] }

  def reports(&) = capture_error_reports(JobOrder::StaleDraftOrderError, &)

  def mails(&)
    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs(&)
    ActionMailer::Base.deliveries
  end

  def text_of(mail) = Nokogiri::HTML((mail.html_part || mail).body.decoded).text.squish

  def reason_text(reason) = I18n.t("job_orders.status_reasons.#{reason}", locale: :en)

  describe "the payment link" do
    it "is refused, with the unpriced tasks named, before Shopify is asked anything" do
      order = order_in(:completed)
      unprice!(order)

      result = fresh(order).checkout_link

      expect(result.reason).to eq(:service_price_missing)
      expect(result.error.task_titles).to eq(["Bracket"])
      expect(result.value).to be_nil
      expect(shopify.calls).to be_empty
    end

    it "names an untitled task by its number" do
      order = order_in(:completed)
      task = unprice!(order)
      task.update_columns(title: "")

      expect(fresh(order).checkout_link.error.task_titles).to eq(["##{task.id}"])
    end

    it "serves a current draft of a completed order with one read and without the lock" do
      order = with_draft(order_in(:completed))

      result = order.checkout_link

      expect([result.ok?, result.value, result.status]).to eq([true, "https://pay.example/inv-1", nil])
      expect(calls).to eq(%w[getDraftOrder])
    end

    it "serves nothing, and asks once, when Shopify does not answer for a current draft" do
      order = with_draft(order_in(:completed))
      shopify.status = 502

      result = order.checkout_link

      expect([result.ok?, result.value]).to eq([true, nil])
      expect(calls).to eq(%w[getDraftOrder])
      expect(fresh(order).shopify_draft_order_id).to eq(draft_gid)
    end

    it "is a reported refusal when reading a current draft fails outright" do
      order = with_draft(order_in(:completed))
      shopify.on_query = ->(*) { raise Timeout::Error, "slow" }
      result = nil

      captured = reports { result = order.checkout_link }

      expect(result.reason).to eq(:draft_not_voidable)
      expect(captured.map { |report| report.context.slice(:job_order_id, :operation, :where) })
        .to eq([{ job_order_id: order.id, operation: "checkout_link", where: "JobOrder#checkout_link" }])
    end

    it "serves nothing for an order that is not waiting for payment, whatever draft it holds" do
      order = with_draft(order_in(:being_processed))
      result = nil

      sent = mails { result = order.checkout_link }

      expect([result.ok?, result.value, result.status]).to eq([true, nil, JobStatus.being_processed])
      expect(sent).to be_empty
      expect(shopify.calls).to be_empty
      expect(fresh(order).shopify_draft_order_id).to eq(draft_gid)
    end

    it "creates a draft for a completed order without one, mailing nobody" do
      order = order_in(:completed)
      result = nil

      sent = mails { result = fresh(order).checkout_link }

      expect([result.ok?, result.value]).to eq([true, "https://pay.example/inv-1"])
      expect(calls).to eq(%w[draftOrderCreate getDraftOrder])
      expect(sent).to be_empty
      expect(fresh(order).shopify_draft_order_id).to eq(draft_gid)
    end

    it "sends an order whose quote moved behind the draft back to staff, in the owner's name, and mails staff" do
      order = with_draft(order_in(:completed), fingerprint: "an older quote")
      result = nil

      sent = mails { result = order.checkout_link }

      expect([result.ok?, result.value]).to eq([true, nil])
      expect(statuses(order).last).to eq(["Waiting for Staff Approval", owner, "invoice_mismatch"])
      expect(fresh(order).shopify_draft_order_id).to be_nil
      expect(sent.size).to eq(1)
      expect(sent.first.subject).to include(order.id.to_s)
      expect(text_of(sent.first)).to include(reason_text("invoice_mismatch"))
      expect(text_of(sent.first)).not_to include(reason_text("owner_change"))
    end

    it "reads the lock-free way or not by the status the caller passes" do
      order = with_draft(order_in(:completed))
      result = nil

      sent = mails { result = order.checkout_link(JobStatus.staff_approval) }

      expect([result.value, result.status]).to eq(["https://pay.example/inv-1", JobStatus.completed])
      expect(sent).to be_empty
    end

    it "serves nothing, mailing nobody, when Shopify does not answer under the lock" do
      order = with_draft(order_in(:completed), fingerprint: "an older quote")
      shopify.status = 502
      result = nil

      sent = mails { result = order.checkout_link }

      expect([result.ok?, result.value]).to eq([true, nil])
      expect(sent).to be_empty
      expect(statuses(order).size).to eq(1)
    end

    it "makes a new draft when the stored one is gone, whether or not it still matches the quote" do
      [:current, "an older quote"].each do |fingerprint|
        order = with_draft(order_in(:completed), fingerprint: fingerprint)
        order.update_columns(shopify_draft_order_id: "gid://shopify/DraftOrder/7")
        shopify.missing_ids = ["gid://shopify/DraftOrder/7"]
        result = nil

        sent = mails { result = fresh(order).checkout_link }

        expect(result.value).to eq("https://pay.example/inv-1"), fingerprint.to_s
        expect(fresh(order).shopify_draft_order_id).to eq(draft_gid)
        expect(sent).to be_empty
      end
    end

    it "is refused when reading or deleting an old draft under the lock fails outright" do
      %w[getDraftOrder draftOrderDelete].each do |failing|
        order = with_draft(order_in(:completed), fingerprint: nil)
        shopify.on_query = ->(query, _) { raise Timeout::Error, "slow" if query.include?(failing) }

        result = order.checkout_link

        expect(result.reason).to eq(:draft_not_voidable), failing
        expect(fresh(order).shopify_draft_order_id).to eq(draft_gid)
      end
    end

    it "reports no problem when the draft it just made is already gone" do
      order = order_in(:completed)
      shopify.draft_missing = true
      result = nil

      captured = capture_error_reports { result = fresh(order).checkout_link }

      expect([result.ok?, result.value]).to eq([true, nil])
      expect(captured).to be_empty
    end

    it "is :busy, keeping no draft id, when the database gives up during the read after creating" do
      order = order_in(:completed)
      shopify.on_query = ->(query, _) { raise ActiveRecord::LockWaitTimeout if query.include?("getDraftOrder") }

      result = fresh(order).checkout_link

      expect(result.reason).to eq(:busy)
      expect(fresh(order).shopify_draft_order_id).to be_nil
    end

    it "replaces a draft from before fingerprints with a new one" do
      order = with_draft(order_in(:completed), fingerprint: nil)

      expect(order.checkout_link.value).to eq("https://pay.example/inv-1")
      expect(calls).to eq(%w[getDraftOrder draftOrderDelete draftOrderCreate getDraftOrder])
    end

    it "keeps a draft from before fingerprints that Shopify reports paid, and serves nothing" do
      order = with_draft(order_in(:completed), fingerprint: nil)
      shopify.delete_returns_nothing = true
      shopify.draft_status = "COMPLETED"

      result = order.checkout_link

      expect(result.reason).to eq(:draft_not_voidable)
      expect(calls).not_to include("draftOrderCreate")
      expect(fresh(order).shopify_draft_order_id).to eq(draft_gid)
    end

    it "keeps the new draft and serves no link when only the read after creating it fails" do
      order = order_in(:completed)
      shopify.on_query = ->(query, _) { raise Timeout::Error, "slow" if query.include?("getDraftOrder") }
      result = nil

      captured = capture_error_reports(Timeout::Error) { result = fresh(order).checkout_link }

      expect([result.ok?, result.value]).to eq([true, nil])
      expect(captured.map { |report| [report.handled?, report.context.slice(:job_order_id, :where)] })
        .to eq([[true, { job_order_id: order.id, where: "JobOrder#create follow-up fetch" }]])
      expect(fresh(order).shopify_draft_order_id).to eq(draft_gid)
    end

    it "is refused, storing nothing, when Shopify does not create the draft" do
      order = order_in(:completed)
      shopify.user_errors = [{ "field" => "x", "message" => "Bad line item" }]

      result = fresh(order).checkout_link

      expect(result.reason).to eq(:draft_not_voidable)
      expect(fresh(order).shopify_draft_order_id).to be_nil
    end
  end

  describe "a refusal" do
    let(:order) { order_in(:being_processed) }

    def complete_with(error)
      order.transition!(from: JobStatus.being_processed, to: JobStatus.completed, actor: staff) { raise error }
    end

    it "is :busy for a lock wait that timed out, and is not reported" do
      captured = capture_error_reports(ActiveRecord::LockWaitTimeout) do
        expect(complete_with(ActiveRecord::LockWaitTimeout).reason).to eq(:busy)
      end

      expect(captured).to be_empty
    end

    it "is :deadlock for a deadlock, and is reported with the order and the operation" do
      captured = capture_error_reports(ActiveRecord::Deadlocked) do
        expect(complete_with(ActiveRecord::Deadlocked).reason).to eq(:deadlock)
      end

      expect(captured.map(&:context).map { |context| context.slice(:job_order_id, :refusal, :where) })
        .to eq([{ job_order_id: order.id, refusal: :deadlock, where: "JobOrder#transition!" }])
      expect(captured.first.context[:operation]).to start_with("transition! ")
        .and include("Currently being Processed", "-> Completed (Waiting for Payment)")
    end

    it "drops the unsaved changes the failed attempt left on the record" do
      order.transition!(from: JobStatus.being_processed, to: JobStatus.completed, actor: staff) do
        order.user_comments = "set during the attempt"
        raise ActiveRecord::LockWaitTimeout
      end

      expect(order.user_comments).to be_nil
    end

    it "is not reported when the sweep's look at an orphan draft is refused" do
      order_id = order.id # creates the order, and with it the status rows
      completed_id = JobStatus.completed.id
      sweep = lambda do
        described_class.reconcile_orphan_draft!(order_id, "gid://shopify/DraftOrder/7",
                                                may_delete: true, completed_id: completed_id)
      end
      captured = capture_error_reports do
        expect(sweep.call.reason).to eq(:draft_not_voidable)
        shopify.on_query = ->(*) { raise ActiveRecord::Deadlocked }
        expect(sweep.call.reason).to eq(:deadlock)
      end

      expect(captured).to be_empty
    end

    it "is :order_missing for an order whose row is gone or deleted, with nothing written" do
      gone = order_in(:being_processed)
      described_class.find(gone.id).destroy!
      order.update_columns(is_deleted: true)

      [gone, order].each do |missing|
        result = missing.transition!(from: JobStatus.being_processed, to: JobStatus.completed, actor: staff)
        expect(result.reason).to eq(:order_missing)
        expect(result.error).to be_a(ActiveRecord::RecordNotFound) if missing == gone
      end
      expect(statuses(order).size).to eq(1)
    end
  end

  describe "completing an order" do
    it "writes Completed for an order with something to pay" do
      order = order_in(:being_processed)

      result = order.complete!(by: staff)

      expect([result.ok?, result.value]).to eq([true, :completed])
      expect(statuses(order).drop(1)).to eq([["Completed (Waiting for Payment)", staff, nil]])
    end

    it "goes straight on to Paid for a free order, deleting its open draft" do
      order = make_job_order!(owner: owner, status_key: :being_processed)
      order.update_columns(shopify_draft_order_id: draft_gid)

      result = order.complete!(by: staff)

      expect([result.ok?, result.value]).to eq([true, :paid])
      expect(statuses(order).drop(1).map(&:first))
        .to eq(["Completed (Waiting for Payment)", "Paid (Waiting for Pick-Up)"])
      expect(calls).to eq(%w[getDraftOrder draftOrderDelete])
      expect(fresh(order).shopify_draft_order_id).to be_nil
    end

    it "is refused from any other status" do
      (JobStatus::STATUS_NAMES.keys - %i[being_processed]).each do |key|
        order = order_in(key)

        expect(order.complete!(by: staff).reason).to eq(:wrong_state), key.to_s
        expect(statuses(order).size).to eq(1)
      end
    end

    it "is refused while a service line has no price" do
      order = order_in(:being_processed)
      unprice!(order)

      expect(fresh(order).complete!(by: staff).reason).to eq(:service_price_missing)
      expect(statuses(order).size).to eq(1)
    end

    it "is refused without anyone to record it" do
      order = order_in(:being_processed)

      expect(order.complete!(by: nil).reason).to eq(:invalid_status_row)
      expect(statuses(order).size).to eq(1)
    end
  end

  describe "an owner's change" do
    def change(order, &block)
      result = nil
      sent = mails { result = order.apply_owner_change!(actor: owner, &block) }
      [result, sent]
    end

    def rename!(order) = order.job_tasks.sole.update!(title: "Renamed")

    def reprice!(order) = order.job_tasks.sole.job_task_quote.update!(price: 25)

    it "is refused once money was taken, without running the change" do
      %i[paid picked_up].each do |key|
        order = order_in(key)
        ran = false

        result, sent = change(order) { ran = true }

        expect([result.reason, ran, sent.size]).to eq([:wrong_state, false, 0]), key.to_s
      end
    end

    it "is applied and leaves the status of an order that is not quoted" do
      %i[draft staff_approval declined].each do |key|
        order = order_in(key)

        result, sent = change(order) { reprice!(order) }

        expect([result.ok?, result.value, sent.size]).to eq([true, false, 0]), key.to_s
        expect(statuses(order).size).to eq(1)
        expect(order.job_tasks.sole.job_task_quote.reload.price).to eq(25)
      end
    end

    it "leaves a quoted order where it is when nothing billed or made changed" do
      order = order_in(:user_approval)

      result, sent = change(order) { rename!(order) }

      expect([result.ok?, result.value, sent.size]).to eq([true, false, 0])
      expect(statuses(order).size).to eq(1)
    end

    it "sends a quoted order back to staff when the amounts change, even after they were already read" do
      order = order_in(:user_approval)
      expect(order.total_price).to eq(20)

      result, sent = change(order) { reprice!(order) }

      expect([result.ok?, result.value]).to eq([true, true])
      expect(statuses(order).last).to eq(["Waiting for Staff Approval", owner, "owner_change"])
      expect(sent.size).to eq(1)
      expect(text_of(sent.first)).to include(reason_text("owner_change"))
      expect(text_of(sent.first)).not_to include(reason_text("invoice_mismatch"))
    end

    it "sends a quoted order back when only the work changes" do
      order = order_in(:waiting_processed)

      result, = change(order) { order.job_tasks.sole.update!(job_type: JobType.find_by!(name: "3D Print")) }

      expect(result.value).to be(true)
      expect(statuses(order).last.first).to eq("Waiting for Staff Approval")
    end

    it "keeps nothing and mails nobody when the change does not validate" do
      order = order_in(:user_approval)

      result, sent = change(order) do
        reprice!(order)
        order.job_tasks.sole.job_task_quote.update!(price: -1)
      end

      expect(result.reason).to eq(:change_invalid)
      expect(result.error.message).to include("Price")
      expect(sent).to be_empty
      expect(order.job_tasks.sole.job_task_quote.reload.price).to eq(20)
    end
  end

  describe "retiring a stale draft" do
    def draft_on(key, deleted: false)
      order = key ? order_in(key) : create(:job_order, user: owner)
      order.update_columns(shopify_draft_order_id: draft_gid, is_deleted: deleted)
      order
    end

    it "refuses an order that does not exist" do
      expect(described_class.retire_stale_draft!(0).reason).to eq(:order_missing)
    end

    it "deletes the open draft of a live order that is not waiting for payment" do
      order = draft_on(:declined)

      result = described_class.retire_stale_draft!(order.id)

      expect([result.ok?, result.value]).to eq([true, :deleted])
      expect(fresh(order).shopify_draft_order_id).to be_nil
    end

    it "deletes the open draft of a deleted order, also one waiting for payment or without a status" do
      [draft_on(:completed, deleted: true), draft_on(nil, deleted: true)].each do |order|
        expect(order.retire_stale_draft!.value).to eq(:deleted)
        expect(fresh(order).shopify_draft_order_id).to be_nil
      end
    end

    it "keeps the paid draft of an order that was paid, deleted or not" do
      shopify.draft_status = "COMPLETED"

      [draft_on(:paid), draft_on(:paid, deleted: true)].each do |order|
        result = order.retire_stale_draft!
        expect([result.ok?, result.value]).to eq([true, :kept])
        expect(fresh(order).shopify_draft_order_id).to eq(draft_gid)
      end
    end

    it "skips an order waiting for payment, one without a status and one without a draft, asking Shopify nothing" do
      without_draft = order_in(:declined)

      [draft_on(:completed), draft_on(nil), without_draft].each do |order|
        result = order.retire_stale_draft!
        expect([result.ok?, result.value]).to eq([true, :skipped])
      end
      expect(shopify.calls).to be_empty
    end
  end
end
