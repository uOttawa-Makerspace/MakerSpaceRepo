require "rails_helper"

RSpec.describe OrderItem, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:proficient_project).without_validating_presence }
      it { should belong_to(:order).without_validating_presence }
    end
  end

  describe "Validations" do
    context "quantity" do
      it { should validate_presence_of(:quantity) }
      it do
        should validate_numericality_of(:quantity).only_integer.is_greater_than(
                 0
               )
      end
    end

    context "product_present" do
      it "should validate product present (true)" do
        order_item = build(:order_item)
        expect(order_item.valid?).to be_truthy
      end

      it "should validate product present (false)" do
        order_item = build(:order_item, proficient_project_id: "")
        expect(order_item.valid?).to be_falsey
      end
    end

    context "order_present" do
      it "should validate the order present (true)" do
        order_item = build(:order_item)
        expect(order_item.valid?).to be_truthy
      end

      it "should validate the order present (false)" do
        order_item = build(:order_item, order_id: "")
        expect(order_item.valid?).to be_falsey
      end
    end
  end

  describe "before_save" do
    context "finalize" do
      it "should set the unit price and quantity" do
        order_item = build(:order_item, quantity: 2)
        order_item.save
        expect(OrderItem.last.unit_price).to eq(10.0)
        expect(OrderItem.last.total_price).to eq(20.0)
      end
    end
  end
end

# ---- Chunk 8 characterization (shop) ---------------------------------------
RSpec.describe OrderItem, type: :model do
  let(:order) { create(:order) }
  let(:project) { create(:proficient_project, cc: 12) }

  describe "#unit_price / #total_price" do
    it "reads the project's cc while unsaved" do
      item = order.order_items.new(proficient_project: project, quantity: 3)
      expect(item.unit_price).to eq(12)
      expect(item.total_price).to eq(36)
    end

    it "freezes the price at first save and ignores later project price changes" do
      item = order.order_items.create!(proficient_project: project, quantity: 2)
      project.update!(cc: 50)
      item.reload
      expect([item.unit_price, item.total_price]).to eq([12, 24])
      item.update!(quantity: 4)
      expect([item.unit_price, item.total_price]).to eq([12, 48])
    end

    it "stores decimals with 3 digits and the default status" do
      item = order.order_items.create!(proficient_project: project, quantity: 1)
      expect(item.reload.unit_price).to be_a(BigDecimal)
      expect(item.status).to eq("In progress")
    end

    it "raises (NoMethodError) asking the price of an unsaved item with no project" do
      expect { OrderItem.new(quantity: 1).unit_price }.to raise_error(NoMethodError)
    end
  end

  describe "validations (custom messages)" do
    it "requires a project and an order" do
      item = OrderItem.new(quantity: 1)
      expect(item).not_to be_valid
      expect(item.errors[:proficient_project]).to eq(["is not valid"])
      expect(item.errors[:order]).to eq(["is not a valid order."])
    end

    it "rejects non-integer and non-positive quantities" do
      [0, -1, 1.5].each do |q|
        item = order.order_items.new(proficient_project: project, quantity: q)
        expect(item).not_to be_valid
        expect(item.errors[:quantity]).to be_present
      end
    end
  end

  describe "scopes" do
    it "filters by item status and by completed order" do
      done = create(:order, :completed)
      a = create(:order_item, order: done, status: "Awarded")
      b = create(:order_item, order: order, status: "In progress")
      c = create(:order_item, order: order, status: "Waiting for approval")
      expect(OrderItem.awarded).to contain_exactly(a)
      expect(OrderItem.in_progress).to contain_exactly(b)
      expect(OrderItem.waiting_for_approval).to contain_exactly(c)
      expect(OrderItem.completed_order).to contain_exactly(a)
    end
  end

  describe "revoking and awarding a project badge",
           mutant_expression: %w[OrderItem#revoke OrderItem#award! OrderItem#project_items OrderItem#deactivate_badge
                                 OrderItem#grant_badge OrderItem#other_awarded_items OrderItem#lock_order_and_items
                                 OrderItem#lock_project_items] do
    let(:staff) { create(:user, :staff) }
    let(:buyer) { create(:user) }
    let(:item) do
      create(:order_item, order: create(:order, :completed, user_id: buyer.id), status: "Waiting for approval")
    end
    let(:certification) { Certification.unscoped.find_by!(user_id: buyer.id) }

    before { item.award!(staff, admin_comments: "ok") }

    it "deactivates the granted certification on revoke" do
      expect(item.revoke(staff)).to be(true)
      expect(item).to be_revoked
      expect(certification).not_to be_active
      expect(certification.demotion_staff).to eq(staff)
    end

    # Two revokes that reach the same rows lock them in one order.
    it "deactivates the certifications it locks in id order" do
      second = create(:certification, user: buyer, level: certification.level)
      create(:proficient_project_session, certification: second, proficient_project: item.proficient_project,
                                          user: buyer)
      Certification.where(id: certification.id).update_all(updated_at: Time.current) # stored behind the later one
      read_rows_in_stored_order
      written = []
      allow_any_instance_of(Certification).to receive(:update!).and_wrap_original do |original, *args|
        written << original.receiver.id
        original.call(*args)
      end

      item.revoke(staff)

      expect(written).to eq([certification.id, second.id])
    end

    it "keeps the certification and its session when revoking" do
      item.revoke(staff)
      expect(Certification.unscoped.where(user_id: buyer.id).count).to eq(1)
      expect(ProficientProjectSession.count).to eq(1)
    end

    it "changes nothing when revoking a revoked item" do
      item.revoke(staff)
      expect { expect(item.revoke(staff)).to be(true) }.not_to change { certification.reload.attributes }
    end

    it "restores the certification when a revoked item is awarded again" do
      item.revoke(staff)
      expect(item.award!(staff)).to be(true)
      expect(certification).to be_active
      expect(item).to be_awarded
    end

    it "approves without a second certification when the user already holds one from a training session" do
      training = item.proficient_project.training
      held = Certification.certify_user(
        create(:training_session, training: training, level: item.proficient_project.level).id,
        create(:user).id, item.proficient_project.level
      )
      other = create(:order_item, order: create(:order, :completed, user_id: held.user_id), proficient_project: item.proficient_project,
                                  status: "Waiting for approval")
      expect { expect(other.award!(staff)).to be(true) }.not_to change(Certification, :count)
      expect(other).to be_awarded
      expect(ProficientProjectSession.where(certification_id: held.id)).to be_empty
    end

    it "refuses to award an awarded item again" do
      expect(item.award!(staff)).to be(false)
      expect(ProficientProjectSession.count).to eq(1)
    end

    it "does not award an item that is in progress" do
      other = create(:order_item, order: create(:order, :completed, user_id: buyer.id), status: "In progress")
      expect(other.award!(staff)).to be(false)
      expect(other.reload.status).to eq("In progress")
    end

    it "reports false with the reasons on the item, and writes nothing, when the revoke does not save" do
      item.update_column(:quantity, 0)
      expect(item.revoke(staff)).to be(false)
      expect(item.errors[:quantity]).to be_present
      expect(item.reload.status).to eq("Awarded")
      expect(certification).to be_active
    end

    it "reports false with the order error for an item that has no order" do
      orphan = OrderItem.new(proficient_project: create(:proficient_project), quantity: 1, status: "Awarded")
      orphan.save(validate: false)
      expect(orphan.revoke(staff)).to be(false)
      expect(orphan.errors[:order]).to be_present
    end

    # Another submission for the badge the item above was approved for.
    def sibling(user: buyer, project: item.proficient_project, status: "Awarded")
      order = create(:order, :completed, user_id: user.id)
      create(:order_item, order: order, proficient_project: project, status: status)
    end

    it "keeps the badge while another approved item of the same user, training and level backs it" do
      badge = item.proficient_project
      same = create(:proficient_project, training: badge.training, level: badge.level)
      sibling(project: same)

      expect(item.revoke(staff)).to be(true)
      expect(certification).to be_active
    end

    it "is not backed by another user's item, a cancelled order's, or one of another training or level" do
      training = item.proficient_project.training
      sibling(user: create(:user))
      sibling.order.update_columns(cancelled_at: Time.current)
      sibling(project: create(:proficient_project, training: training, level: "Advanced"))
      sibling(project: create(:proficient_project, level: item.proficient_project.level))
      sibling(status: "Waiting for approval")

      expect(item.revoke(staff)).to be(true)
      expect(certification).not_to be_active
    end

    it "leaves a badge that was given back alone when the revoked item is revoked again" do
      item.revoke(staff)
      certification.update!(active: true)

      expect(item.revoke(staff)).to be(true)
      expect(certification.reload).to be_active
    end

    it "refuses a second approval from a copy loaded before the first" do
      waiting = sibling(project: create(:proficient_project), status: "Waiting for approval")
      stale = OrderItem.find(waiting.id)
      expect(waiting.award!(staff)).to be(true)

      expect(stale.award!(staff)).to be(false)
    end

    it "leaves a badge demoted by hand with the reason it was given" do
      certification.update!(active: false, demotion_reason: "safety", demotion_staff: staff)

      expect(item.revoke(create(:user, :admin))).to be(true)
      expect(certification.reload).to have_attributes(demotion_reason: "safety", demotion_staff: staff)
    end

    it "records who restored the badge when a revoked item is approved again" do
      item.revoke(staff)
      other_staff = create(:user, :staff)

      expect(item.award!(other_staff)).to be(true)
      expect(ProficientProjectSession.where(certification_id: certification.id).pluck(:user_id))
        .to contain_exactly(staff.id, other_staff.id)
    end

    it "grants no badge when the approval cannot be saved" do
      other = sibling(project: create(:proficient_project), status: "Waiting for approval")

      expect { other.award!(staff, quantity: 0) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(Certification.for_projects(buyer.id, other.proficient_project.training_id, other.proficient_project.level))
        .to be_empty
      expect(other.reload.status).to eq("Waiting for approval")
    end

    it "leaves the item approved when the badge cannot be deactivated" do
      # The database holds every certification to a level the model accepts, so the certification is made to fail
      # its validation here instead.
      allow_any_instance_of(Certification).to receive(:valid?) do |record, *|
        record.errors.add(:level, :inclusion)
        false
      end

      expect { item.revoke(staff) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(item.reload.status).to eq("Awarded")
    end

    it "refuses to approve or revoke the item of a cancelled order" do
      waiting = sibling(project: create(:proficient_project), status: "Waiting for approval")
      [item, waiting].each { |cancelled| cancelled.order.update_columns(cancelled_at: Time.current) }

      expect(item.revoke(staff)).to be(false)
      expect(item.errors).to be_added(:order, :cancelled)
      expect(certification).to be_active
      expect(item.reload.status).to eq("Awarded")

      expect(waiting.award!(staff)).to be(false)
      expect(waiting.errors).to be_added(:order, :cancelled)
      expect(waiting.reload.status).to eq("Waiting for approval")
    end

    it "revokes an item approved again since the caller loaded it as revoked" do
      item.revoke(staff)
      stale = OrderItem.find(item.id)
      item.award!(staff)

      expect(stale.revoke(staff)).to be(true)
      expect(OrderItem.where(id: item.id).pick(:status)).to eq("Revoked")
      expect(certification).not_to be_active
    end
  end

  describe "#charge" do
    it "is the price of the item in whole CC" do
      item = order.order_items.create!(proficient_project: project, quantity: 3)

      expect(item.reload.charge).to eq(36).and be_an(Integer)
    end

    it "is nil for an item that can no longer be bought" do
      item = order.order_items.create!(proficient_project: project, quantity: 1)
      item.update_column(:quantity, 0)

      expect(item.charge).to be_nil
    end
  end

  describe "#paid_amount" do
    it "is what was stored at checkout, fraction and all, whatever the project costs now" do
      item = order.order_items.create!(proficient_project: project, quantity: 3)
      project.update!(cc: 50)
      expect(item.reload.paid_amount).to eq(36)

      item.update_column(:total_price, BigDecimal("12.5"))
      expect(item.paid_amount).to eq(BigDecimal("12.5"))
    end

    it "is nil for an old row that never stored one" do
      item = order.order_items.create!(proficient_project: project, quantity: 3)
      item.update_columns(total_price: nil, unit_price: nil)

      expect(item.paid_amount).to be_nil
    end
  end

  describe "#finalize" do
    it "stores the unit price and the total when an item is added to a cart and when its quantity changes" do
      item = order.order_items.create!(proficient_project: project, quantity: 3)
      expect(OrderItem.where(id: item.id).pick(:unit_price, :total_price)).to eq([12, 36])

      item.update!(quantity: 5)
      expect(OrderItem.where(id: item.id).pick(:unit_price, :total_price)).to eq([12, 60])
    end
  end

  describe "#awarded?" do
    it "is true only for an approved item" do
      expect(OrderItem.new(status: "Awarded").awarded?).to be(true)
      expect(OrderItem.new(status: "Revoked").awarded?).to be(false)
    end
  end
end
