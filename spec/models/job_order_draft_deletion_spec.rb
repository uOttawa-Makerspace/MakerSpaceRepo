# frozen_string_literal: true

require "rails_helper"

# The one rule for deleting a job order's Shopify draft by its id (JobOrder::DraftDeletion, private to JobOrder) and
# the refusal it raises (JobOrder.stale_draft!). Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe "JobOrder draft deletion",
               type: :model,
               mutant_expression: ["JobOrder.stale_draft!", "JobOrder.not_deleted_by_shopify!",
                                   "JobOrder::DraftDeletion*", "JobOrder#delete_draft_unless_paid"] do
  include JobOrderSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let!(:shopify) { stub_shopify_admin! }
  let(:deletion) { JobOrder.const_get(:DraftDeletion) }
  let(:gid) { "gid://shopify/DraftOrder/4401" }
  let(:logged) { [] }
  let(:locked) { [{ "field" => ["id"], "message" => "locked" }] }

  before do
    seed_job_statuses!
    allow(Rails.logger).to receive(:warn) { |line = nil, &block| logged << (line || block&.call).to_s }
  end

  def refusals = logged.grep(/\AShopify refused/)

  def order_with_stored_draft!
    make_job_order!(owner: owner, status_key: :completed).tap { |o| o.update!(shopify_draft_order_id: gid) }
  end

  def draft(status: "OPEN", tags: [JobOrder.draft_order_operating_tag, "job_order:7"])
    { "id" => gid, "status" => status, "tags" => tags }
  end

  describe ".stale_draft!" do
    it "raises with the message alone when there are no user errors" do
      expect { JobOrder.stale_draft!("not settled") }.to raise_error(JobOrder::StaleDraftOrderError) { |e|
        expect(e.message).to eq("not settled")
      }
    end

    it "adds Shopify's refusal, by field and count, when there are user errors" do
      expect { JobOrder.stale_draft!("not settled", locked) }.to raise_error(JobOrder::StaleDraftOrderError) { |e|
        expect(e.message).to eq("not settled: 1 user error(s) on id")
      }
    end

    it "words a refused delete the same way" do
      expect { JobOrder.not_deleted_by_shopify!(locked) }.to raise_error(JobOrder::StaleDraftOrderError) { |e|
        expect(e.message).to eq("Shopify did not delete the draft order: 1 user error(s) on id")
      }
    end
  end

  describe "#delete_draft_unless_paid" do
    it "deletes the order's own draft, forgets its id and says so" do
      order = order_with_stored_draft!

      expect(order.send(:delete_draft_unless_paid)).to eq(:deleted)
      expect(shopify.deleted_ids).to eq([gid])
      expect(order.reload.shopify_draft_order_id).to be_nil
    end

    it "clears the id when Shopify no longer has the draft" do
      order = order_with_stored_draft!
      shopify.delete_user_errors = locked
      shopify.missing_ids << gid

      expect(order.send(:delete_draft_unless_paid)).to eq(:cleared)
      expect(order.reload.shopify_draft_order_id).to be_nil
    end

    it "refuses a paid draft and keeps the stored id" do
      order = order_with_stored_draft!
      shopify.delete_user_errors = locked
      shopify.draft_statuses[gid] = "COMPLETED"

      expect { order.send(:delete_draft_unless_paid) }
        .to raise_error(JobOrder::StaleDraftOrderError, "the draft order is already paid (COMPLETED)")
      expect(order.reload.shopify_draft_order_id).to eq(gid)
    end

    it "refuses a draft Shopify keeps open, with Shopify's refusal, and labels the log line with the order" do
      order = order_with_stored_draft!
      shopify.delete_user_errors = locked

      expect { order.send(:delete_draft_unless_paid) }
        .to raise_error(JobOrder::StaleDraftOrderError,
                        "Shopify did not delete the draft order: 1 user error(s) on id")
      expect(order.reload.shopify_draft_order_id).to eq(gid)
      expect(refusals).to eq(["Shopify refused draft order delete (JobOrder #{order.id}, draft #{gid}): locked"])
    end
  end

  describe "#delete_unless_completed!" do
    let(:marker) { 7 }

    def settle(marker: self.marker) = deletion.delete_unless_completed!(gid, marker: marker)

    it "answers :cleared, deleting nothing, when Shopify no longer has the draft" do
      shopify.missing_ids << gid

      expect(settle).to eq(:cleared)
      expect(shopify.deleted_ids).to eq([])
    end

    it "answers :kept, deleting nothing, for a paid draft" do
      shopify.draft_statuses[gid] = "COMPLETED"
      shopify.draft_pages = [[draft(status: "COMPLETED")]]

      expect(settle).to eq(:kept)
      expect(shopify.deleted_ids).to eq([])
    end

    %w[OPEN INVOICE_SENT].each do |status|
      it "deletes an unpaid #{status} draft marked for the order" do
        shopify.draft_statuses[gid] = status
        tags = [JobOrder.draft_order_operating_tag, "job_order:#{marker}"]
        shopify.draft_pages = [[draft(status: status, tags: tags)]]

        expect(settle).to eq(:deleted)
        expect(shopify.deleted_ids).to eq([gid])
      end
    end

    it "refuses a draft not marked for the order, naming the order, and deletes nothing" do
      shopify.draft_pages = [[draft(tags: [JobOrder.draft_order_operating_tag, "job_order:8"])]]

      expect { settle }.to raise_error(JobOrder::StaleDraftOrderError,
                                       "the draft order is not marked for job order #7 of this environment")
      expect(shopify.deleted_ids).to eq([])
    end

    it "refuses a draft whose status is unknown, naming it, and deletes nothing" do
      shopify.draft_statuses[gid] = "ARCHIVED"
      shopify.draft_pages = [[draft(status: "ARCHIVED", tags: [JobOrder.draft_order_operating_tag, "job_order:7"])]]

      expect { settle }.to raise_error(JobOrder::StaleDraftOrderError,
                                       'the draft order has the unknown status "ARCHIVED"')
      expect(shopify.deleted_ids).to eq([])
    end

    it "refuses a draft with no tags, as not marked, and one with no status, as of unknown status" do
      allow(Payments::ShopifyAdapter::DraftOrders).to receive(:fetch_or_raise)
        .and_return([:found, { "id" => gid, "status" => "OPEN" }])
      expect { settle }.to raise_error(JobOrder::StaleDraftOrderError,
                                       "the draft order is not marked for job order #7 of this environment")

      allow(Payments::ShopifyAdapter::DraftOrders).to receive(:fetch_or_raise)
        .and_return([:found, { "id" => gid, "tags" => [JobOrder.draft_order_operating_tag, "job_order:7"] }])
      expect { settle }.to raise_error(JobOrder::StaleDraftOrderError, "the draft order has the unknown status nil")
    end

    it "answers :kept when the draft was paid between the check and the delete" do
      shopify.lose_delete_race = :paid
      shopify.draft_pages = [[draft(tags: [JobOrder.draft_order_operating_tag, "job_order:7"])]]

      expect(settle).to eq(:kept)
    end

    it "asks nothing about a marker when the caller opts out of it (the order's own stored draft)" do
      shopify.draft_pages = [[draft(tags: ["other"])]]

      expect(settle(marker: nil)).to eq(:deleted)
      expect(shopify.deleted_ids).to eq([gid])
    end

    it "labels the refused-delete log line with the marked order, or with no record when opted out" do
      shopify.draft_pages = [[draft(tags: [JobOrder.draft_order_operating_tag, "job_order:7"])]]
      shopify.delete_user_errors = locked

      expect { settle }.to raise_error(JobOrder::StaleDraftOrderError)
      expect { settle(marker: nil) }.to raise_error(JobOrder::StaleDraftOrderError)
      expect(refusals).to eq(["Shopify refused draft order delete (JobOrder 7, draft #{gid}): locked",
                              "Shopify refused draft order delete (no record, draft #{gid}): locked"])
    end

    it "turns an unexpected error into a refusal naming the error" do
      allow(Payments::ShopifyAdapter::DraftOrders).to receive(:fetch_or_raise).and_raise(ArgumentError, "boom")

      expect { settle }.to raise_error(JobOrder::StaleDraftOrderError, "ArgumentError: boom")
    end
  end

  describe "#delete" do
    it "answers :kept for a paid draft when the caller keeps paid drafts" do
      shopify.delete_user_errors = locked
      shopify.draft_statuses[gid] = "COMPLETED"

      expect(deletion.delete(gid, paid: :keep, record: "JobOrder 3")).to eq(:kept)
    end

    it "answers :cleared when the draft vanished and :deleted when Shopify deleted it" do
      expect(deletion.delete(gid, paid: :refuse, record: "JobOrder 3")).to eq(:deleted)

      shopify.delete_user_errors = locked
      shopify.missing_ids << gid
      expect(deletion.delete(gid, paid: :refuse, record: "JobOrder 3")).to eq(:cleared)
    end

    it "passes the record label to the refusal log line" do
      shopify.delete_user_errors = locked

      expect { deletion.delete(gid, paid: :refuse, record: "JobOrder 3") }.to raise_error(JobOrder::StaleDraftOrderError)
      expect(refusals).to eq(["Shopify refused draft order delete (JobOrder 3, draft #{gid}): locked"])
    end

    it "refuses with the fail-closed error when Shopify does not answer the follow-up read" do
      shopify.delete_user_errors = locked
      shopify.on_query = ->(query, _) { shopify.status = 502 unless query.include?("draftOrderDelete") }

      expect { deletion.delete(gid, paid: :refuse, record: "JobOrder 3") }.to raise_error(JobOrder::StaleDraftOrderError)
    end
  end
end
