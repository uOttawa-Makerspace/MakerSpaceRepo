# frozen_string_literal: true

require "rails_helper"

RSpec.describe Membership, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, :regular_user) }
  let(:tier) { create(:membership_tier, title_en: "1 Semester Membership", title_fr: "Adhesion", duration: 120, internal_price: 25, external_price: 40) }

  it { should belong_to(:user) }
  it { should belong_to(:membership_tier) }

  describe "one open checkout per member and tier" do
    let(:other_tier) { create(:membership_tier, title_en: "Other tier") }

    def pending(tier_for = tier) = Membership.new(user: user, membership_tier: tier_for, status: "pending")

    it "refuses a second pending membership for the same member and tier, saying why" do
      pending.save!
      second = pending

      expect(second).not_to be_valid
      expect(second.errors.full_messages).to eq(["Membership tier already has an open checkout for this member"])
      expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique, /index_memberships_on_pending_user_and_tier/)
    end

    it "allows a pending membership beside closed ones, for another tier and for another member" do
      %w[paid failed expired revoked].each { |status| create(:membership, user: user, membership_tier: tier, status: status) }
      pending.save!

      expect(pending(other_tier)).to be_valid
      expect(Membership.new(user: create(:user), membership_tier: tier, status: "pending")).to be_valid
      expect(create(:membership, user: user, membership_tier: tier, status: "paid")).to be_persisted
    end
  end

  # The limit is the first end of term (30 April, 31 August or 31 December) on or after the day one year from today.
  describe ".renewal_closed?", mutant_expression: "Membership.renewal_closed?" do
    def closed?(today, covered_until)
      travel_to(Time.zone.parse("#{today} 12:00")) do
        Membership.renewal_closed?(covered_until && Time.zone.parse(covered_until))
      end
    end

    it "is open to a member with no cover" do
      expect(closed?("2027-01-10", nil)).to be(false)
    end

    {
      "2027-04-30" => ["2028-04-30 00:00", "2028-04-29 23:59"],
      "2027-05-01" => ["2028-08-31 00:00", "2028-08-30 23:59"],
      "2027-09-01" => ["2028-12-31 00:00", "2028-12-30 23:59"],
      "2027-12-31" => ["2028-12-31 00:00", "2028-12-30 23:59"],
      "2028-02-29" => ["2029-04-30 00:00", "2029-04-29 23:59"]
    }.each do |today, (reaching, short_of)|
      it "closes on #{today} at #{reaching} and not at #{short_of}, days being Ottawa's" do
        expect([closed?(today, reaching), closed?(today, short_of)]).to eq([true, false])
      end
    end

    it "stays closed for cover that runs past the term's end" do
      expect(closed?("2027-01-10", "2028-07-01 00:00")).to be(true)
    end

    it "reads a time given in another zone as its day in Ottawa" do
      travel_to(Time.zone.parse("2027-01-10 12:00")) do
        expect(Membership.renewal_closed?(Time.utc(2028, 4, 30, 2))).to be(false)
      end
    end
  end

  describe "status enum" do
    it "defaults new rows to 'pending', in the model and in the database" do
      expect(Membership.new.status).to eq("pending")
      expect(Membership.columns_hash["status"].default).to eq("pending")
    end

    it "knows pending/paid/failed/expired/revoked and rejects anything else" do
      expect(Membership.statuses.keys).to eq(%w[pending paid failed expired revoked])
      expect { Membership.new(status: "bogus") }.to raise_error(ArgumentError)
    end

    it "exposes predicate and bang helpers" do
      m = create(:membership, user: user, membership_tier: tier, status: "pending")
      expect(m).to be_pending
      m.paid!
      expect(m.reload).to be_paid
    end
  end

  describe "dates" do
    it "a pending membership has none until it is paid" do
      m = Membership.create!(user: user, membership_tier: tier)
      expect([m.start_date, m.end_date]).to eq([nil, nil])
    end

    it "a paid membership made without dates starts now and ends `duration` DAYS later" do
      freeze = Time.utc(2026, 1, 10, 15)
      travel_to(freeze) do
        m = Membership.create!(user: user, membership_tier: tier, status: "paid")
        expect(m.start_date).to eq(freeze)
        expect(m.end_date).to eq(Time.zone.at(freeze) + 120.days)
      end
    end

    it "a paid membership made without dates stacks after the latest ACTIVE (paid, unexpired) one" do
      base_end = 10.days.from_now.change(usec: 0)
      create(:membership, user: user, membership_tier: tier, status: "paid", end_date: base_end)
      m = Membership.create!(user: user, membership_tier: tier, status: "paid")
      expect(m.start_date).to be_within(1.second).of(base_end)
      expect(m.end_date).to be_within(1.second).of(base_end + 120.days)
    end

    it "does not stack after pending, revoked or expired memberships" do
      freeze_time do
        create(:membership, user: user, membership_tier: tier, status: "pending", end_date: 10.days.from_now)
        create(:membership, user: user, membership_tier: tier, status: "revoked", end_date: 10.days.from_now)
        create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 1.day.ago)
        m = Membership.create!(user: user, membership_tier: tier, status: "paid")
        expect(m.start_date).to eq(Time.current)
      end
    end

    it "keeps explicitly given dates" do
      s = 2.days.from_now.change(usec: 0)
      m = Membership.create!(user: user, membership_tier: tier, status: "paid", start_date: s, end_date: s + 3.days)
      expect([m.start_date, m.end_date]).to eq([s, s + 3.days])
    end
  end

  describe "#mark_paid_if_pending dates" do
    let(:clicked) { Time.utc(2026, 1, 1, 12) }
    let(:membership) { travel_to(clicked) { Membership.create!(user: user, membership_tier: tier) } }

    it "starts the membership when it is paid, not when it was clicked" do
      membership
      travel_to(clicked + 9.days) do
        expect(membership.mark_paid_if_pending).to be(true)
        membership.reload
        expect(membership).to be_paid
        expect(membership.start_date).to eq(clicked + 9.days)
        expect(membership.end_date).to eq(Time.zone.at(clicked + 9.days) + 120.days)
      end
    end

    it "starts after the member's active membership when there is one" do
      membership
      current_end = clicked + 29.days
      travel_to(clicked + 9.days) do
        create(:membership, user: user, membership_tier: tier, status: "paid", start_date: clicked - 30.days, end_date: current_end)
        membership.mark_paid_if_pending
        membership.reload
        expect(membership.start_date).to eq(current_end)
        expect(membership.end_date).to eq(Time.zone.at(current_end) + 120.days)
      end
    end

    it "stacks two pending memberships paid one after the other" do
      other = travel_to(clicked) { Membership.create!(user: user, membership_tier: create(:membership_tier, duration: 30)) }
      membership
      travel_to(clicked + 2.days) do
        membership.mark_paid_if_pending
        other.mark_paid_if_pending
      end
      expect(other.reload.start_date).to eq(membership.reload.end_date)
      expect(other.end_date).to eq(Time.zone.at(membership.end_date) + 30.days)
    end

    it "records the payment as the membership's last update" do
      membership
      travel_to(clicked + 9.days) do
        membership.mark_paid_if_pending
        expect(membership.reload.updated_at).to eq(Time.current)
      end
    end

    it "changes nothing when the membership is no longer pending" do
      membership.update_column(:status, "revoked")
      expect { membership.mark_paid_if_pending }.not_to(change { membership.reload.attributes })
    end
  end

  describe ".grant!" do
    it "makes a paid membership of the tier's duration, stacked after the latest active one" do
      base_end = 10.days.from_now.change(usec: 0)
      create(:membership, user: user, membership_tier: tier, status: "paid", end_date: base_end)
      m = Membership.grant!(user, tier)
      expect(m).to be_paid
      expect(m.start_date).to eq(base_end)
      expect(m.end_date).to eq(Time.zone.at(base_end) + 120.days)
    end

    it "adds a second paid membership of the same tier, ending later, for an order paid by email" do
      first = Membership.grant!(user, tier)
      second = Membership.grant!(user, tier)
      expect(second).to be_persisted
      expect(second.end_date).to be > first.end_date
      expect(user.memberships.paid.where(membership_tier: tier).count).to eq(2)
    end
  end

  describe ".grant_custom!" do
    let!(:custom) { create(:membership_tier, title_en: "Custom Membership", duration: 1) }

    it "makes a paid membership of the given days, stacked after the latest active one" do
      freeze_time do
        current = create(:membership, user: user, membership_tier: tier, status: "paid",
                                      start_date: 1.day.ago, end_date: 3.days.from_now)

        granted = Membership.grant_custom!(user, 10)

        expect(granted).to have_attributes(status: "paid", membership_tier: custom, start_date: current.end_date,
                                           end_date: current.end_date + 10.days)
      end
    end

    it "records the grant in the member's change history, with who made it" do
      admin = create(:user, :admin)

      granted = Membership.grant_custom!(user, 10, by: admin)

      expect(AdminChange.where(subject_id: user.id).map { |change| [change.action, change.actor_id, change.details] })
        .to eq([["membership_granted", admin.id, { "membership_id" => granted.id, "days" => 10 }]])
    end

    it "refuses the same grant made again within a minute, adding nothing" do
      freeze_time do
        Membership.grant_custom!(user, 10)

        travel 59.seconds
        expect { Membership.grant_custom!(user, 10) }.to raise_error(Membership::DuplicateGrant)
        expect(user.memberships.count).to eq(1)
      end
    end

    it "allows a grant of other days, or the same grant once a minute has passed" do
      freeze_time do
        Membership.grant_custom!(user, 10)
        expect(Membership.grant_custom!(user, 11)).to be_persisted
      end
      travel_to(61.seconds.from_now) { expect(Membership.grant_custom!(user, 10)).to be_persisted }

      expect(user.memberships.count).to eq(3)
    end

    it "is not refused by a matching membership that is revoked, of another tier or of another member" do
      freeze_time do
        Membership.grant_custom!(user, 10).revoke!
        create(:membership, user: user, membership_tier: tier, status: "paid",
                            start_date: Time.current, end_date: 10.days.from_now)
        Membership.grant_custom!(create(:user, :regular_user), 10)

        expect(Membership.grant_custom!(user, 10)).to be_persisted
      end
    end
  end

  describe "a second paid Shopify membership of the same tier" do
    def pay_checkout(draft_id)
      pending = Membership.claim_pending(user, tier.id)
      pending.update_columns(shopify_draft_order_id: draft_id)
      pending.mark_paid_if_pending
      pending.reload
    end

    it "is paid and stacked after the first" do
      first = pay_checkout("gid://shopify/DraftOrder/1")
      second = pay_checkout("gid://shopify/DraftOrder/2")
      expect([first, second]).to all(be_paid)
      expect(second.start_date).to eq(first.end_date)
      expect(user.memberships.paid.where(membership_tier: tier).count).to eq(2)
    end
  end

  describe ".active scope and #active?" do
    it "includes only paid memberships whose end_date is in the future, newest end first" do
      soon = create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 2.days.from_now)
      later = create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 9.days.from_now)
      create(:membership, user: user, membership_tier: tier, status: "pending", end_date: 9.days.from_now)
      create(:membership, user: user, membership_tier: tier, status: "revoked", end_date: 9.days.from_now)
      create(:membership, user: user, membership_tier: tier, status: "failed", end_date: 9.days.from_now)
      create(:membership, user: user, membership_tier: tier, status: "expired", end_date: 9.days.from_now)
      create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 1.second.ago)
      expect(Membership.active.to_a).to eq([later, soon])
      expect(later.active?).to be(true)
      expect(Membership.new(end_date: 1.day.ago, status: "paid").active?).to be(false)
      expect(Membership.new(end_date: 1.day.from_now, status: "revoked").active?).to be(false)
      expect(Membership.new(end_date: nil, status: "paid").active?).to be(false)
    end

    it "is exposed per user by User#active_membership" do
      m = create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 5.days.from_now)
      expect(user.active_membership).to eq(m)
      expect(create(:user, :regular_user).active_membership).to be_nil
    end
  end

  describe "#upcoming?" do
    it "is a paid membership that has not started yet" do
      membership = Membership.new(status: "paid", start_date: 1.day.from_now, end_date: 2.days.from_now)
      expect(membership.upcoming?).to be(true)
    end

    it "is not a membership that has started, has no start date yet, or is not paid" do
      expect(Membership.new(status: "paid", start_date: 1.minute.ago, end_date: 1.day.from_now).upcoming?).to be(false)
      expect(Membership.new(status: "paid", start_date: nil, end_date: 1.day.from_now).upcoming?).to be(false)
      expect(Membership.new(status: "pending", start_date: 1.day.from_now).upcoming?).to be(false)
      expect(Membership.new(status: "revoked", start_date: 1.day.from_now).upcoming?).to be(false)
    end
  end

  describe ".calculate_end_date" do
    it "is the latest end of the member's own active memberships, ignoring other members' and inactive ones" do
      freeze_time do
        other_member = create(:user, :regular_user)
        create(:membership, user: other_member, membership_tier: tier, status: "paid", end_date: 90.days.from_now)
        create(:membership, user: user, membership_tier: tier, status: "revoked", end_date: 60.days.from_now)
        expect(Membership.calculate_end_date(user)).to eq(Time.current)

        create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 20.days.from_now)
        create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 5.days.from_now)
        expect(Membership.calculate_end_date(user)).to eq(20.days.from_now)
      end
    end

    it "is now without an active membership, else the latest active end_date" do
      freeze_time do
        expect(Membership.calculate_end_date(user)).to eq(Time.current)
        e = 7.days.from_now.change(usec: 0)
        create(:membership, user: user, membership_tier: tier, status: "paid", end_date: e)
        expect(Membership.calculate_end_date(user)).to be_within(1.second).of(e)
      end
    end
  end

  describe ".covered_until" do
    it "is nil without an active membership, else the latest end of the member's own active ones" do
      freeze_time do
        create(:membership, user: create(:user, :regular_user), membership_tier: tier, end_date: 90.days.from_now)
        expect(Membership.covered_until(user)).to be_nil

        create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 20.days.from_now)
        create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 5.days.from_now)
        expect(Membership.covered_until(user)).to eq(20.days.from_now)
      end
    end
  end

  describe "#revocable?" do
    it "is true only for a paid membership" do
      %w[paid pending failed expired revoked].each do |status|
        expect(Membership.new(status: status)).to have_attributes(revocable?: status == "paid")
      end
    end
  end

  describe "#revoke!" do
    it "revokes a paid membership" do
      m = create(:membership, user: user, membership_tier: tier, status: "paid")
      m.revoke!
      expect(m.reload).to be_revoked
    end

    %w[pending failed expired revoked].each do |status|
      it "refuses a #{status} membership and changes nothing" do
        m = create(:membership, user: user, membership_tier: tier, status: status)
        expect { m.revoke! }.to raise_error(Membership::NotRevocable, "This membership is #{status}, not paid, so it cannot be revoked.")
        expect(m.reload.status).to eq(status)
      end
    end
  end

  describe "tier delegation and faculty flag" do
    it "delegates duration and renders the title for the current locale" do
      m = Membership.new(user: user, membership_tier: tier)
      expect(m.duration).to eq(120)
      expect(m.membership_title).to eq("1 Semester Membership")
      I18n.with_locale(:fr) { expect(m.membership_title).to eq("Adhesion") }
    end

    it "#faculty? matches 'faculty' anywhere in the English title, any case" do
      expect(Membership.new(membership_tier: build(:membership_tier, title_en: "Faculty Membership")).faculty?).to be(true)
      expect(Membership.new(membership_tier: build(:membership_tier, title_en: "FACULTY of Eng")).faculty?).to be(true)
      expect(Membership.new(membership_tier: tier).faculty?).to be(false)
    end
  end

  describe "Shopify draft-order seam" do
    it "tags drafts with the env-specific membership tag and builds the line item from the user's price" do
      expect(Membership.shopify_draft_order_key_name).to eq("membership")
      expect(Membership.draft_order_operating_tag).to eq("makerepo_test_membership")
      m = Membership.new(user: build(:user, identity: "definitely_not_internal"), membership_tier: tier)
      expect(m.shopify_draft_order_line_items)
        .to eq([{ originalUnitPriceWithCurrency: { amount: "40.0", currencyCode: "CAD" }, quantity: 1, title: "1 Semester Membership" }])
    end

    it "#checkout_link returns the invoice URL of the (stubbed) draft order" do
      stub_shopify_admin!
      m = create(:membership, user: user, membership_tier: tier, status: "pending")
      expect(m.checkout_link).to eq("https://shop.example.test/invoices/abc")
      expect(m.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
    end

    it "the concern's draft order is returned on first use, not nil" do
      fake = stub_shopify_admin!
      m = create(:membership, user: user, membership_tier: tier, status: "pending")
      expect(m.send(:shopify_draft_order)).to include("invoiceUrl" => fake.invoice_url)
      expect(m.reload.shopify_draft_order_id).to eq(fake.draft_id)
    end

    it "#checkout_link is asked once per membership" do
      fake = stub_shopify_admin!
      m = create(:membership, user: user, membership_tier: tier, status: "pending")
      2.times { m.checkout_link }
      expect(fake.calls.size).to eq(2) # one create, one fetch
    end

    it "#checkout_link serves the draft from its own creation even when Shopify does not show it yet, once" do
      fake = stub_shopify_admin!
      fake.draft_missing = true
      m = create(:membership, user: user, membership_tier: tier, status: "pending")
      expect(m.checkout_link).to eq(fake.invoice_url)
      expect(fake.calls.count { |c| c[:query].include?("draftOrderCreate") }).to eq(1)
      expect(fake.deleted_ids).to be_empty
      expect(m.reload).to be_pending
      expect(m.shopify_draft_order_id).to eq(fake.draft_id)
    end

    it "#checkout_link deletes its new draft and raises when the membership can no longer take one" do
      fake = stub_shopify_admin!
      m = create(:membership, user: user, membership_tier: tier, status: "pending")
      allow(m).to receive(:create_remote_draft_order).and_wrap_original do |original, *args|
        original.call(*args).tap { Membership.where(id: m.id).update_all(status: "revoked") }
      end
      expect { m.checkout_link }.to raise_error(/no draft order to serve/)
      expect(fake.deleted_ids).to eq([fake.draft_id])
    end

    it "#checkout_link raises when Shopify does not answer the draft order check" do
      fake = stub_shopify_admin!
      m = create(:membership, user: user, membership_tier: tier, status: "pending", shopify_draft_order_id: "gid://shopify/DraftOrder/9001")
      fake.status = 500
      expect { m.checkout_link }.to raise_error(/did not answer/)
    end

    it "#checkout_link replaces a draft Shopify no longer has, keeping the membership pending" do
      fake = stub_shopify_admin!
      fake.missing_ids << "gid://shopify/DraftOrder/9001"
      fake.draft_id = "gid://shopify/DraftOrder/9002"
      m = create(:membership, user: user, membership_tier: tier, status: "pending", shopify_draft_order_id: "gid://shopify/DraftOrder/9001")
      expect(m.checkout_link).to eq(fake.invoice_url)
      expect(m.reload).to be_pending
      expect(m.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9002")
    end

    describe ".begin_purchase" do
      let!(:fake) { stub_shopify_admin! }
      let(:old_id) { "gid://shopify/DraftOrder/9001" }
      let(:new_id) { "gid://shopify/DraftOrder/9002" }

      def reprice!
        tier.update!(external_price: 55)
        fake.draft_id = new_id
      end

      it "returns the invoice URL of the user's pending checkout, reusing its draft while the price is unchanged" do
        expect(Membership.begin_purchase(user, tier.id)).to eq(fake.invoice_url)
        expect(Membership.begin_purchase(user, tier.id)).to eq(fake.invoice_url)
        expect(user.memberships.count).to eq(1)
        expect(fake.calls.count { |c| c[:query].include?("draftOrderCreate") }).to eq(1)
        expect(fake.deleted_ids).to be_empty
      end

      it "replaces the draft of a checkout whose price has changed: the old one is deleted first, then a new one made" do
        Membership.begin_purchase(user, tier.id)
        reprice!

        expect(Membership.begin_purchase(user, tier.id)).to eq(fake.invoice_url)

        membership = user.memberships.sole
        expect(membership).to be_pending
        expect(membership.shopify_draft_order_id).to eq(new_id)
        expect(fake.deleted_ids).to eq([old_id])
        queries = fake.calls.map { |c| c[:query][/draftOrder(Create|Delete)/] }.compact
        expect(queries).to eq(%w[draftOrderCreate draftOrderDelete draftOrderCreate])
        expect(fake.calls.select { |c| c[:query].include?("draftOrderCreate") }.last[:variables].dig(:input, :lineItems, 0, :originalUnitPriceWithCurrency, :amount)).to eq("55.0")
      end

      it "keeps serving the old draft, and reports it, when the old draft cannot be deleted" do
        Membership.begin_purchase(user, tier.id)
        reprice!
        fake.delete_user_errors = [{ "field" => "id", "message" => "not deletable" }]
        allow(Rails.error).to receive(:report)

        expect(Membership.begin_purchase(user, tier.id)).to eq(fake.invoice_url)

        expect(Rails.error).to have_received(:report)
        membership = user.memberships.sole
        expect(membership).to be_pending
        expect(membership.shopify_draft_order_id).to eq(old_id)
        expect(fake.calls.count { |c| c[:query].include?("draftOrderCreate") }).to eq(1)
      end

      it "labels the refused-delete log line of the old draft with the membership" do
        Membership.begin_purchase(user, tier.id)
        reprice!
        fake.delete_user_errors = [{ "field" => "id", "message" => "not deletable" }]
        allow(Rails.error).to receive(:report)
        logged = []
        allow(Rails.logger).to receive(:warn) { |line = nil, &block| logged << (line || block&.call).to_s }

        Membership.begin_purchase(user, tier.id)

        label = "Membership #{user.memberships.sole.id}, draft #{old_id}"
        expect(logged.grep(/\AShopify refused/)).to eq(["Shopify refused draft order delete (#{label}): not deletable"])
      end

      it "does not replace a draft that is already paid, whatever its price" do
        Membership.begin_purchase(user, tier.id)
        reprice!
        fake.draft_statuses[old_id] = "COMPLETED"

        expect(Membership.begin_purchase(user, tier.id)).to eq(fake.invoice_url)

        expect(user.memberships.sole.shopify_draft_order_id).to eq(old_id)
        expect(fake.deleted_ids).to be_empty
        expect(fake.calls.count { |c| c[:query].include?("draftOrderCreate") }).to eq(1)
      end

      it "replaces a draft Shopify no longer has on the same checkout, without a failed row" do
        Membership.begin_purchase(user, tier.id)
        fake.missing_ids << old_id
        fake.draft_id = new_id
        fake.invoice_urls[new_id] = "https://shop.example.test/invoices/new"

        expect(Membership.begin_purchase(user, tier.id)).to eq("https://shop.example.test/invoices/new")

        expect(user.memberships.sole).to be_pending
        expect(user.memberships.sole.shopify_draft_order_id).to eq(new_id)
        expect(user.memberships.failed).to be_empty
        expect(fake.calls.count { |c| c[:query].include?("draftOrderCreate") }).to eq(2)
      end

      it "serves the draft another request stored when this one holds an out-of-date row" do
        Membership.begin_purchase(user, tier.id)
        stale = Membership.find(user.memberships.sole.id)
        Membership.where(id: stale.id).update_all(shopify_draft_order_id: new_id)
        fake.invoice_urls[new_id] = "https://shop.example.test/invoices/winner"
        fake.missing_ids << old_id

        expect(stale.checkout_link).to eq("https://shop.example.test/invoices/winner")

        expect(user.memberships.sole.shopify_draft_order_id).to eq(new_id)
        expect(user.memberships.failed).to be_empty
        expect(fake.calls.count { |c| c[:query].include?("draftOrderCreate") }).to eq(1)
      end
    end

    context "when the new draft order cannot be kept" do
      let!(:fake) { stub_shopify_admin! }
      let!(:m) { create(:membership, user: user, membership_tier: tier, status: "pending") }
      let(:reports) { [] }

      before { allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] } }

      it "deletes it and re-raises when storing its id fails" do
        allow(m).to receive(:lock!).and_raise(ActiveRecord::LockWaitTimeout, "x")
        expect { m.checkout_link }.to raise_error(ActiveRecord::LockWaitTimeout)
        expect(fake.deleted_ids).to eq(["gid://shopify/DraftOrder/9001"])
        expect(m.reload.shopify_draft_order_id).to be_nil
      end

      it "deletes it when another request stored an id first" do
        m.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/1")
        m2 = Membership.find(m.id)
        m2.send(:create_shopify_draft_order)
        expect(fake.deleted_ids).to eq(["gid://shopify/DraftOrder/9001"])
        expect(m.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/1")
      end

      it "returns the winner's invoice URL, fetches the winner's draft and deletes its own when another request stores first" do
        winner = "gid://shopify/DraftOrder/1"
        allow(m).to receive(:create_remote_draft_order).and_wrap_original do |original, *args|
          original.call(*args).tap { Membership.find(m.id).update_column(:shopify_draft_order_id, winner) }
        end
        fake.invoice_url = "https://shop.example.test/invoices/winner"

        expect(m.checkout_link).to eq("https://shop.example.test/invoices/winner")
        expect(fake.calls.last[:variables][:id]).to eq(winner)
        expect(fake.deleted_ids).to eq(["gid://shopify/DraftOrder/9001"])
        expect(m.reload.shopify_draft_order_id).to eq(winner)
      end

      it "does not keep a draft for a membership that is no longer pending" do
        m.update_column(:status, "revoked")
        Membership.find(m.id).send(:create_shopify_draft_order)
        expect(fake.deleted_ids).to eq(["gid://shopify/DraftOrder/9001"])
        expect(m.reload.shopify_draft_order_id).to be_nil
      end

      it "reports, and does not raise, when Shopify will not delete the unused draft" do
        fake.delete_user_errors = [{ "field" => "id", "message" => "not deletable" }]
        m.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/1")
        expect { Membership.find(m.id).send(:create_shopify_draft_order) }.not_to raise_error
        error, opts = reports.first
        expect(error.message).to include("did not delete the unused draft order")
        expect(opts[:context]).to include(membership_id: m.id, step: "delete_unused_shopify_draft_order")
      end

      it "leaves an unused draft that was paid meanwhile alone, without a report" do
        fake.delete_user_errors = [{ "field" => "id", "message" => "completed" }]
        fake.draft_statuses["gid://shopify/DraftOrder/9001"] = "COMPLETED"
        m.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/1")
        Membership.find(m.id).send(:create_shopify_draft_order)
        expect(reports).to be_empty
        expect(m.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/1")
      end

      it "the loser of the race holds the winner's id, read from the row" do
        stale = Membership.find(m.id)
        m.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/1")
        stale.send(:create_shopify_draft_order)
        expect(stale.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/1")
      end
    end

    it "storing a new draft counts as checkout activity (updated_at moves to now)" do
      stub_shopify_admin!
      m = travel_to(10.days.ago) { create(:membership, user: user, membership_tier: tier, status: "pending") }
      freeze_time do
        m.checkout_link
        expect(m.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
        expect(m.updated_at).to eq(Time.current)
      end
    end

    describe "#checkout_link edge cases" do
      let!(:fake) { stub_shopify_admin! }
      let(:old_id) { "gid://shopify/DraftOrder/9001" }
      let(:winner) { "gid://shopify/DraftOrder/1" }
      let(:m) { create(:membership, user: user, membership_tier: tier, status: "pending") }

      def with_draft(gid = old_id) = m.tap { m.update_columns(shopify_draft_order_id: gid) }

      # Changes the membership row the moment Shopify is asked to run `mutation`, as another request would.
      def meanwhile(mutation, **columns)
        fake.on_query = lambda do |query, _|
          Membership.where(id: m.id).update_all(columns) if query.include?(mutation)
        end
      end

      def report_of(message, membership_id)
        context = { membership_id: membership_id, step: "delete_stale_shopify_draft_order" }
        [an_object_having_attributes(message: message), { handled: true, severity: :error, context: context }]
      end

      it "sends a faculty member to the home page without calling Shopify" do
        faculty_tier = create(:membership_tier, title_en: "Faculty Membership")
        faculty = create(:membership, user: user, membership_tier: faculty_tier, status: "pending")

        expect(faculty.checkout_link).to eq("/")
        expect(fake.calls).to be_empty
        expect(faculty.reload.shopify_draft_order_id).to be_nil
      end

      it "raises when the draft Shopify returns has no invoice URL" do
        fake.invoice_urls[old_id] = nil

        expect { with_draft.checkout_link }.to raise_error(RuntimeError, "Draft order #{old_id} has no invoice URL")
      end

      it "raises CheckoutClosed, keeping no draft, when the membership expires while its draft is made" do
        meanwhile("draftOrderCreate", status: "expired")

        expect { m.checkout_link }
          .to raise_error(Membership::Checkout::CheckoutClosed,
                          "Membership #{m.id} was expired while its draft was being made")
        expect(fake.deleted_ids).to eq([fake.draft_id])
        expect(m.reload.shopify_draft_order_id).to be_nil
      end

      it "names the membership when another request closed it while its draft was made" do
        meanwhile("draftOrderCreate", status: "paid")

        expect { m.checkout_link }.to raise_error(RuntimeError, "Membership #{m.id} has no draft order to serve")
      end

      it "raises, rather than replace it, when the draft another request stored is not on Shopify yet" do
        meanwhile("draftOrderCreate", shopify_draft_order_id: winner)
        fake.missing_ids << winner

        expect { m.checkout_link }.to raise_error(RuntimeError, "Draft order #{winner} is not on Shopify yet")
        expect(m.reload.shopify_draft_order_id).to eq(winner)
      end

      it "raises, reporting why, when a draft gone from Shopify cannot be released" do
        fake.missing_ids << old_id
        fake.on_query = ->(query, _) { raise "Shopify unreachable" if query.include?("draftOrderDelete") }
        allow(Rails.error).to receive(:report)

        expect { with_draft.checkout_link }
          .to raise_error(RuntimeError, "Draft order #{old_id} is gone from Shopify but could not be released")

        error, options = report_of("Shopify unreachable", m.id)
        expect(Rails.error).to have_received(:report).with(error, **options)
        expect(m.reload.shopify_draft_order_id).to eq(old_id)
      end

      it "reports a stale draft Shopify keeps open, naming it, and keeps serving it" do
        Membership.begin_purchase(user, tier.id)
        tier.update!(external_price: 55)
        fake.delete_user_errors = [{ "field" => "id", "message" => "not deletable" }]
        allow(Rails.error).to receive(:report)

        expect(Membership.begin_purchase(user, tier.id)).to eq(fake.invoice_url)

        error, options = report_of("Shopify did not delete the stale draft order #{old_id}", user.memberships.sole.id)
        expect(Rails.error).to have_received(:report).with(error, **options)
      end

      it "keeps serving a repriced draft that is paid while Shopify is asked to delete it, making no other" do
        Membership.begin_purchase(user, tier.id)
        tier.update!(external_price: 55)
        fake.draft_id = "gid://shopify/DraftOrder/9002"
        fake.lose_delete_race = :paid
        allow(Rails.error).to receive(:report)

        expect(Membership.begin_purchase(user, tier.id)).to eq(fake.invoice_url)

        expect(user.memberships.sole.shopify_draft_order_id).to eq(old_id)
        expect(fake.created_ids).to eq([old_id])
        expect(Rails.error).not_to have_received(:report)
      end

      it "raises when another request stores a draft Shopify does not show while the stale one is replaced" do
        fake.missing_ids.push(old_id, winner)
        meanwhile("draftOrderDelete", shopify_draft_order_id: winner)

        expect { with_draft.checkout_link }
          .to raise_error(RuntimeError, "Draft order #{winner} is not on Shopify right after it was made")
        expect(fake.created_ids).to be_empty
      end

      it "takes a draft whose line states a blank price as priced right" do
        with_draft
        fake.draft_prices[old_id] = ""

        expect(m.checkout_link).to eq(fake.invoice_url)
        expect(fake.deleted_ids).to be_empty
      end
    end

    describe "status changes from pending" do
      %w[paid failed expired revoked].each do |status|
        it "mark_paid_if_pending leaves a #{status} membership as it is" do
          m = create(:membership, user: user, membership_tier: tier, status: status)
          expect(m.mark_paid_if_pending).to be(false)
          expect(m.reload.status).to eq(status)
        end
      end
    end
  end

  describe "gating" do
    it "membership only drives display/labels: User#has_active_membership? mirrors Membership.active and nothing else gates on it" do
      expect(user.has_active_membership?).to be_falsey
      create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 5.days.from_now)
      expect(user.has_active_membership?).to be_truthy
      %w[revoked pending failed expired].each do |status|
        Membership.update_all(status: status)
        expect(user.reload.has_active_membership?).to be_falsey
      end
    end
  end
end
