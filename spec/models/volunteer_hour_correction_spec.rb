# frozen_string_literal: true

require "rails_helper"

RSpec.describe VolunteerHour, "correction", type: :model, mutant_expression: "VolunteerHour*" do
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :volunteer_with_volunteer_program) }
  let(:task) { create(:volunteer_task, title: "booth", cc: 8, hours: 3) }
  let(:hour) { create(:volunteer_hour, user: member, volunteer_task: task, total_time: 3, approval: true) }

  def history = AdminChange.where(action: "volunteer_hours_corrected")

  describe "#correctable_by?" do
    it "is true for an admin on somebody else's approved row" do
      expect(hour.correctable_by?(admin)).to be(true)
    end

    it "is false for staff, volunteers, other users and a guest" do
      [create(:user, :staff), member, create(:user, :regular_user), User.new].each do |user|
        expect(hour.correctable_by?(user)).to be(false)
      end
    end

    it "is false for an admin's own hours" do
      hour.update!(user: admin)
      expect(hour.correctable_by?(admin)).to be(false)
    end

    it "is false for a pending or rejected row" do
      [nil, false].each do |approval|
        hour.update!(approval: approval)
        expect(hour.correctable_by?(admin)).to be(false)
      end
    end
  end

  describe "#member" do
    it "is the member who worked the hours, also when the account was deleted" do
      expect(hour.member).to eq(member)
      member.update_columns(deleted: true)
      expect(hour.reload.member).to eq(member)
    end
  end

  describe ".hours_from" do
    it "reads 0 up to 999.99 with at most 2 decimals, spaces around allowed" do
      {"0" => 0, " 2.5 " => 2.5, ".25" => 0.25, "999.99" => 999.99}.each do |text, hours|
        expect(described_class.hours_from(text)).to eq(BigDecimal(hours.to_s))
      end
    end

    it "refuses anything else" do
      ["", "  ", nil, "abc", "-1", "1,5", "1e2", "1.234", "1000", "999.999", "2 3", ["2"]].each do |text|
        expect(described_class.hours_from(text)).to be_nil, "accepted #{text.inspect}"
      end
    end
  end

  describe "#correct" do
    it "changes only the hours and records who changed what, from and to" do
      row = hour.reload.attributes.except("total_time", "updated_at")

      expect(hour.correct("1.5", seen: "3.0", by: admin)).to be(true)

      expect(hour.reload.total_time).to eq(1.5)
      expect(hour.attributes.except("total_time", "updated_at")).to eq(row)
      change = history.sole
      expect(change).to have_attributes(subject: member, actor: admin)
      expect(change.details).to eq("volunteer_hour_id" => hour.id, "volunteer_task_id" => task.id,
        "task_title" => "booth", "from" => "3.0", "to" => "1.5")
      expect(change.description).to eq("Volunteer hours for booth corrected from 3.0 to 1.5")
      I18n.with_locale(:fr) do
        expect(change.description).to eq("Heures de bénévolat pour booth corrigées de 3.0 à 1.5")
      end
    end

    it "leaves the CC money of the task as it is" do
      money = CcMoney.create_cc_money_from_approval(task.id, member.id, 8)
      expect { hour.correct("0", seen: "3.0", by: admin) }.not_to(change { [CcMoney.count, money.reload.cc] })
    end

    it "takes 0, keeping the row" do
      expect(hour.correct("0", seen: "3.0", by: admin)).to be(true)
      expect(described_class.find(hour.id).total_time).to eq(0)
    end

    it "changes and records nothing for the value already stored, even from an older form" do
      hour
      expect { expect(hour.correct("3", seen: "1.0", by: admin)).to be(true) }.not_to(change { hour.reload.updated_at })
      expect(history).to be_empty
    end

    it "refuses a form drawn with another value than the stored one, naming the stored one" do
      expect(hour.correct("2", seen: "4.0", by: admin)).to be(false)
      expect(hour.errors.full_messages.sole).to include("They are now 3.0.")
      expect(hour.reload.total_time).to eq(3)
      expect(history).to be_empty
    end

    it "refuses a value that is not a number of hours" do
      expect(hour.correct("-1", seen: "3.0", by: admin)).to be(false)
      expect(hour.errors.full_messages).to eq(["Enter a number of hours from 0 to 999.99, with at most 2 decimals."])
      expect(hour.reload.total_time).to eq(3)
      expect(history).to be_empty
    end

    it "refuses a form that does not say which value it was drawn with" do
      [nil, "", "x"].each do |seen|
        expect(hour.correct("2", seen: seen, by: admin)).to be(false)
        expect(hour.errors.full_messages.sole).to include("They are now 3.0.")
        hour.errors.clear
      end
      expect(hour.reload.total_time).to eq(3)
    end

    it "corrects a row stored without hours, but not to something that is not a number" do
      hour.update_columns(total_time: nil)
      expect(hour.correct("abc", seen: "", by: admin)).to be(false)
      expect(hour.reload.total_time).to be_nil
      expect(hour.correct("2", seen: "", by: admin)).to be(true)
      expect(hour.reload.total_time).to eq(2)
    end

    it "names the stored hours to an older form whatever was typed" do
      expect(hour.correct("abc", seen: "4.0", by: admin)).to be(false)
      expect(hour.errors.full_messages.sole).to include("They are now 3.0.")
    end

    it "refuses a row the model will not save, recording nothing" do
      hour.update_columns(volunteer_task_id: task.id)
      allow(hour).to receive(:update).and_return(false)
      expect(hour.correct("2", seen: "3.0", by: admin)).to be(false)
      expect(history).to be_empty
    end

    it "keeps the hours when the history row cannot be written" do
      allow_any_instance_of(User).to receive(:record_change!).and_raise(ActiveRecord::RecordInvalid)
      expect { hour.correct("2", seen: "3.0", by: admin) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(hour.reload.total_time).to eq(3)
    end

    it "records a correction for a member whose account was deleted" do
      hour
      member.update_columns(deleted: true)
      expect(hour.reload.correct("2", seen: "3.0", by: admin)).to be(true)
      expect(history.sole.subject_id).to eq(member.id)
    end
  end
end
