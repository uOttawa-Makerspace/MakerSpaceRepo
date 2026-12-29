# frozen_string_literal: true

require "rails_helper"

RSpec.describe KioskSignEvent, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:staff) { create(:user, :staff) }
  let(:visitor) { create(:user, :regular_user) }
  let(:space) { create(:space) }

  around { |example| travel_to(Time.zone.local(2026, 11, 10, 12)) { example.run } }

  def sessions = LabSession.where(user: visitor, space: space).active
  def rows = described_class.order(:id).pluck(:actor_id, :visitor_id, :space_id, :action, :created_at)
  def row(action) = [staff.id, visitor.id, space.id, action, Time.zone.now]

  describe ".sign_in" do
    it "starts a session and returns the one row it logged" do
      event = described_class.sign_in(actor: staff, visitor: visitor, space: space)
      expect(sessions.count).to eq(1)
      expect(rows).to eq([row("sign_in")])
      expect(event).to eq(described_class.order(:id).last)
    end

    it "returns nil and logs nothing when the visitor is already signed in there" do
      LabSession.sign_in(visitor, space)
      expect(described_class.sign_in(actor: staff, visitor: visitor, space: space)).to be_nil
      expect(sessions.count).to eq(1)
      expect(rows).to be_empty
    end

    it "ends the visit the visitor had in another space, and logs only the sign in here" do
      LabSession.sign_in(visitor, create(:space))
      described_class.sign_in(actor: staff, visitor: visitor, space: space)
      expect(LabSession.where(user: visitor).active.pluck(:space_id)).to eq([space.id])
      expect(rows).to eq([row("sign_in")])
    end

    it "starts no session when the row cannot be saved" do
      expect { described_class.sign_in(actor: nil, visitor: visitor, space: space) }
        .to raise_error(ActiveRecord::RecordInvalid)
      expect(sessions.count).to eq(0)
    end
  end

  describe ".sign_out" do
    it "ends the session and returns the one row it logged" do
      LabSession.sign_in(visitor, space)
      event = described_class.sign_out(actor: staff, visitor: visitor, space: space)
      expect(sessions.count).to eq(0)
      expect(rows).to eq([row("sign_out")])
      expect(event).to eq(described_class.order(:id).last)
    end

    it "returns nil and logs nothing when the visitor is not signed in there" do
      LabSession.sign_in(visitor, create(:space))
      expect(described_class.sign_out(actor: staff, visitor: visitor, space: space)).to be_nil
      expect(LabSession.where(user: visitor).active.count).to eq(1)
      expect(rows).to be_empty
    end

    it "keeps the session running when the row cannot be saved" do
      LabSession.sign_in(visitor, space)
      expect { described_class.sign_out(actor: nil, visitor: visitor, space: space) }
        .to raise_error(ActiveRecord::RecordInvalid)
      expect(sessions.count).to eq(1)
    end
  end

  describe "a stored row" do
    let(:event) { described_class.sign_in(actor: staff, visitor: visitor, space: space) }

    it "cannot be changed or destroyed" do
      expect { event.update!(action: "sign_out") }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect { event.destroy }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect(rows).to eq([row("sign_in")])
    end

    it "is not read only before it is saved" do
      expect(described_class.new).not_to be_readonly
    end

    it "is read only when the model is told so before saving, as any record can be" do
      expect(described_class.new.tap(&:readonly!)).to be_readonly
    end
  end

  describe ".purge_old!" do
    def log_at(time)
      described_class.create!(actor: staff, visitor: visitor, space: space, action: "sign_in", created_at: time)
    end

    it "deletes the rows older than one year, keeps one exactly a year old, and returns how many went" do
      log_at(1.year.ago - 1.second)
      log_at(2.years.ago)
      edge = log_at(1.year.ago)
      recent = log_at(1.day.ago)

      expect(described_class.purge_old!).to eq(2)
      expect(described_class.pluck(:id)).to contain_exactly(edge.id, recent.id)
      expect(described_class.purge_old!).to eq(0)
    end
  end
end
