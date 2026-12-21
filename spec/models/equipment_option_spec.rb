require "rails_helper"

RSpec.describe EquipmentOption, type: :model do
  describe "Validations" do
    context "presence" do
      it { should validate_presence_of(:name) }
    end

    context "uniqueness" do
      it "refuses a name already stored and allows another case or spacing" do
        create(:equipment_option, name: "Laser")
        expect(EquipmentOption.new(name: "Laser")).not_to be_valid
        expect(EquipmentOption.new(name: "laser")).to be_valid
        expect(EquipmentOption.new(name: " Laser ")).to be_valid
      end
    end
  end

  describe ".add_missing" do
    it "adds each missing name once, matched exactly, and keeps the stored ones" do
      laser = create(:equipment_option, name: "Laser")
      EquipmentOption.add_missing(["Laser", "Mill", "laser", "Mill"])
      expect(EquipmentOption.order(:id).pluck(:name)).to eq(%w[Laser Mill laser])
      expect(EquipmentOption.find_by(name: "Laser")).to eq(laser)
    end
  end

  describe "Scopes" do
    context "show_options" do
      it "should order all equipment options" do
        first_equipment_option =
          create(:equipment_option, name: "a as first letter")
        last_equipment_option =
          create(:equipment_option, name: "z as first letter")
        middle_equipment_option =
          create(:equipment_option, name: "f as first letter")
        expect(EquipmentOption.show_options.count).to eq(3)
        expect(EquipmentOption.show_options.pluck(:name)).to eq(
          [
            first_equipment_option.name,
            middle_equipment_option.name,
            last_equipment_option.name
          ]
        )
      end
    end
  end
end
