# frozen_string_literal: true

require "rails_helper"

RSpec.describe DateRangeFilterable, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:zone) { Time.zone }

  around { |example| travel_to(zone.local(2026, 6, 20, 12)) { example.run } }

  def session_at(time)
    create(:training_session).tap { |session| session.update_columns(created_at: time) }
  end

  describe ".created_on_days" do
    it "takes Dates as whole days in the app time zone, both ends included" do
      before_first = session_at(zone.local(2026, 6, 9, 23, 30))
      first_morning = session_at(zone.local(2026, 6, 10, 0, 0))
      late_last = session_at(zone.local(2026, 6, 12, 23, 59, 59))
      after_last = session_at(zone.local(2026, 6, 13, 0, 0))

      found = TrainingSession.created_on_days(Date.new(2026, 6, 10), Date.new(2026, 6, 12))

      expect(found).to contain_exactly(first_morning, late_last)
      expect(found).not_to include(before_first, after_last)
    end

    it "keeps a whole local day across a clock change" do
      late_on_change_day = session_at(zone.local(2026, 3, 8, 23, 30))
      found = TrainingSession.created_on_days(Date.new(2026, 3, 8), Date.new(2026, 3, 8))
      expect(found).to contain_exactly(late_on_change_day)
    end

    it "reads the column of its own table when joined to tables that also have one" do
      session = session_at(zone.local(2026, 6, 10, 12))
      day = Date.new(2026, 6, 10)
      found = TrainingSession.left_outer_joins(:training, :user).created_on_days(day, day)
      expect(found).to contain_exactly(session)
    end

    it "keeps the default scope of the model" do
      user = create(:user, :regular_user)
      kept = create(:certification, user: user)
      demoted = create(:certification, user: user)
      Certification.unscoped.where(id: [kept.id, demoted.id]).update_all(created_at: zone.local(2026, 6, 10, 12))
      Certification.unscoped.where(id: demoted.id).update_all(active: false)

      expect(Certification.created_on_days(Date.new(2026, 6, 10), Date.new(2026, 6, 10))).to contain_exactly(kept)
    end
  end
end
