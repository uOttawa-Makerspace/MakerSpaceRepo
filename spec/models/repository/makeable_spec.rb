# frozen_string_literal: true

require "rails_helper"

RSpec.describe Repository::Makeable do
  let(:original_owner) { create(:user, :regular_user) }
  let(:maker) { create(:user, :regular_user) }
  let(:co_maker) { create(:user, :regular_user) }
  let!(:original) { create(:repository, owner: original_owner, users: [original_owner], title: "Original") }
  let(:make) { build(:repository, owner: maker, users: [maker, co_maker], title: "A make", make_id: original.id) }

  def add_categories_and_equipment_to(repository)
    option = create(:category_option)
    create(:category, repository: repository, category_option: option, name: "Wood")
    create(:category, repository: repository, category_option: option, name: "Metal")
    create(:equipment, repository: repository, name: "Laser cutter")
  end

  describe "#save_as_make_of!" do
    it "saves the make with its owner and members" do
      make.save_as_make_of!(original)
      expect(Repository.find_by(title: "A make")).to have_attributes(make_id: original.id, user_id: maker.id)
    end

    it "copies the original's categories and equipment onto the make and leaves the original's as they were" do
      add_categories_and_equipment_to(original)
      other = create(:repository, owner: original_owner, users: [original_owner], title: "Other")
      create(:equipment, repository: other, name: "Printer")

      make.save_as_make_of!(original)

      copy = Repository.find_by(title: "A make")
      expect(copy.categories.map { |c| [c.name, c.category_option_id] })
        .to match_array(original.categories.map { |c| [c.name, c.category_option_id] })
      expect(copy.equipments.map(&:name)).to eq(["Laser cutter"])
      expect([original.categories.count, original.equipments.count, other.equipments.count]).to eq([2, 1, 1])
    end

    it "adds one to the original's make count and 15 reputation to each member of the make" do
      make.save_as_make_of!(original)
      expect(original.reload.make).to eq(1)
      expect([maker, co_maker, original_owner].map { |u| u.reload.reputation }).to eq([15, 15, 0])
    end

    it "stores nothing, counts nothing and gives no reputation when a copy fails" do
      add_categories_and_equipment_to(original)
      allow(Equipment).to receive(:create!).and_raise(ActiveRecord::StatementInvalid)

      expect { make.save_as_make_of!(original) }.to raise_error(ActiveRecord::StatementInvalid)

      expect(Repository.find_by(title: "A make")).to be_nil
      expect(Category.where(name: %w[Wood Metal]).count).to eq(2)
      expect([original.reload.make, maker.reload.reputation]).to eq([0, 0])
    end

    it "stores nothing and counts nothing when the make is not valid" do
      make.title = ""
      expect { make.save_as_make_of!(original) }.to raise_error(ActiveRecord::RecordInvalid)
      expect([original.reload.make, maker.reload.reputation]).to eq([0, 0])
    end

    it "stores nothing when the reputation cannot be moved" do
      allow(make).to receive(:move_members_reputation).and_raise(ActiveRecord::StatementInvalid)
      expect { make.save_as_make_of!(original) }.to raise_error(ActiveRecord::StatementInvalid)
      expect([Repository.find_by(title: "A make"), original.reload.make]).to eq([nil, 0])
    end
  end
end
