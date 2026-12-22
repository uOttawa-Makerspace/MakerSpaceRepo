# frozen_string_literal: true

require "rails_helper"

RSpec.describe VolunteerHour, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:user).without_validating_presence }
      it { should belong_to(:volunteer_task).without_validating_presence }
    end
  end

  describe "in the Eastern evening", :eastern_evening do
    it "builds a valid hour dated today" do
      hour = build(:volunteer_hour, :approved1)
      expect(hour.date_of_task.to_date).to eq(Date.current)
      expect(hour).to be_valid
    end
  end

  describe "#scopes" do
    before(:each) do
      create(:volunteer_hour, :approved1)
      create(:volunteer_hour, :approved1)
      create(:volunteer_hour, :not_approved1)
      create(:volunteer_hour, :not_approved1)
      create(:volunteer_hour, :not_approved1)
      create(:volunteer_hour, :not_processed)
    end

    context "approved" do
      it "should get the approved hours" do
        expect(VolunteerHour.approved.count).to eq(2)
      end
    end

    context "rejected" do
      it "should get the rejected hours" do
        expect(VolunteerHour.rejected.count).to eq(3)
      end
    end

    context "processed" do
      it "should get the processed hours" do
        expect(VolunteerHour.processed.count).to eq(5)
      end
    end
  end

  describe ".approved_totals_for" do
    let(:ann) { create(:user) }
    let(:bob) { create(:user) }
    let(:cy) { create(:user) }

    before do
      create(:volunteer_hour, user: ann, approval: true, total_time: 2)
      create(:volunteer_hour, user: ann, approval: true, total_time: 1.5)
      create(:volunteer_hour, user: ann, approval: false, total_time: 10)
      create(:volunteer_hour, user: ann, approval: nil, total_time: 20)
      create(:volunteer_hour, user: bob, approval: true, total_time: 4)
      create(:volunteer_hour, user: cy, approval: true, total_time: 8)
    end

    it "sums only the approved hours of each asked-for user, keyed by user id" do
      totals = VolunteerHour.approved_totals_for([ann.id, bob.id])
      expect(totals.to_h).to eq(ann.id => BigDecimal("3.5"), bob.id => BigDecimal(4))
    end

    it "leaves out users that were not asked for" do
      expect(VolunteerHour.approved_totals_for([bob.id]).keys).to eq([bob.id])
    end

    it "reads as zero for a user without approved hours, and for an unknown id" do
      totals = VolunteerHour.approved_totals_for([ann.id])
      expect(totals[bob.id]).to eq(0)
      expect(totals[0]).to be_a(BigDecimal)
      expect(totals.key?(bob.id)).to be(false)
    end

    it "does not store the zero default for a missing user" do
      totals = VolunteerHour.approved_totals_for([ann.id])
      totals[bob.id]
      expect(totals.size).to eq(1)
    end

    it "runs one query" do
      queries = capture_queries(ignore: %w[SCHEMA], cached: true) do
        VolunteerHour.approved_totals_for([ann.id, bob.id, cy.id])
      end
      expect(queries.size).to eq(1)
    end
  end

  describe ".totals_by_approval" do
    it "reads as a decimal zero in every state without hours" do
      expect(VolunteerHour.totals_by_approval).to eq(requested: 0, approved: 0, rejected: 0)
      expect(VolunteerHour.totals_by_approval[:requested]).to be_a(BigDecimal)
      expect(VolunteerHour.totals_by_approval[:approved]).to be_a(BigDecimal)
      expect(VolunteerHour.totals_by_approval[:rejected]).to be_a(BigDecimal)
    end

    it "adds up every review state, pending included in the requested total only" do
      create(:volunteer_hour, approval: true, total_time: 2)
      create(:volunteer_hour, approval: true, total_time: 1.25)
      create(:volunteer_hour, approval: false, total_time: 4.5)
      create(:volunteer_hour, approval: nil, total_time: 8)
      expect(VolunteerHour.totals_by_approval).to eq(
        requested: BigDecimal("15.75"), approved: BigDecimal("3.25"), rejected: BigDecimal("4.5")
      )
    end

    it "keeps a state with no hours at decimal zero next to states that have some" do
      create(:volunteer_hour, approval: nil, total_time: 3)
      totals = VolunteerHour.totals_by_approval
      expect(totals).to eq(requested: 3, approved: 0, rejected: 0)
      expect(totals[:requested]).to be_a(BigDecimal)
      expect(totals[:approved]).to be_a(BigDecimal)
      expect(totals[:rejected]).to be_a(BigDecimal)
    end

    it "runs one query" do
      create(:volunteer_hour, approval: true, total_time: 2)
      expect(count_queries(ignore: %w[SCHEMA], cached: true) { VolunteerHour.totals_by_approval }).to eq(1)
    end
  end

  describe ".approved_hours_total" do
    it "adds up the approved hours of the scope only" do
      user = create(:user)
      create(:volunteer_hour, user: user, approval: true, total_time: 2)
      create(:volunteer_hour, user: user, approval: true, total_time: 1.25)
      create(:volunteer_hour, user: user, approval: false, total_time: 4)
      create(:volunteer_hour, user: user, approval: nil, total_time: 8)
      create(:volunteer_hour, approval: true, total_time: 16)
      total = VolunteerHour.where(user_id: user.id).approved_hours_total
      expect(total).to eq(BigDecimal("3.25"))
      expect(total).to be_a(BigDecimal)
    end

    it "totals the whole list, not one page of it" do
      user = create(:user)
      create(:volunteer_hour, user: user, approval: true, total_time: 1, created_at: 3.days.ago)
      create(:volunteer_hour, user: user, approval: true, total_time: 2, created_at: 2.days.ago)
      create(:volunteer_hour, user: user, approval: true, total_time: 4, created_at: 1.day.ago)
      page = VolunteerHour.where(user_id: user.id).order(created_at: :desc).limit(2)
      expect(page.approved_hours_total).to eq(7)
    end

    it "adds up in one query" do
      user = create(:user)
      create(:volunteer_hour, user: user, approval: true, total_time: 2)
      expect(count_queries(ignore: %w[SCHEMA], cached: true) { user.volunteer_hours.approved_hours_total }).to eq(1)
    end

    it "reads as a decimal 0 without approved hours" do
      create(:volunteer_hour, approval: nil, total_time: 8)
      expect(VolunteerHour.approved_hours_total).to eq(0)
      expect(VolunteerHour.approved_hours_total).to be_a(BigDecimal)
    end
  end

  describe ".reviewed_for", :skip_bullet do
    let(:ann) { create(:user) }
    let(:bob) { create(:user) }
    let(:cy) { create(:user) }
    let(:task_a) { create(:volunteer_task, title: "task a") }
    let(:task_b) { create(:volunteer_task, title: "task b") }

    let!(:ann_rejected) { create(:volunteer_hour, user: ann, volunteer_task: task_a, approval: false, total_time: 1) }
    let!(:ann_approved) { create(:volunteer_hour, user: ann, volunteer_task: task_b, approval: true, total_time: 2) }
    let!(:ann_pending) { create(:volunteer_hour, user: ann, volunteer_task: task_a, approval: nil, total_time: 3) }
    let!(:bob_approved) { create(:volunteer_hour, user: bob, volunteer_task: task_b, approval: true, total_time: 4) }
    let!(:cy_approved) { create(:volunteer_hour, user: cy, volunteer_task: task_a, approval: true, total_time: 5) }

    it "groups the reviewed hours by user id, approved first, without pending hours" do
      reviewed = VolunteerHour.reviewed_for([ann.id, bob.id])
      expect(reviewed.keys).to match_array([ann.id, bob.id])
      expect(reviewed[ann.id]).to eq([ann_approved, ann_rejected])
      expect(reviewed[bob.id]).to eq([bob_approved])
    end

    it "leaves out users that were not asked for" do
      expect(VolunteerHour.reviewed_for([bob.id]).keys).to eq([bob.id])
    end

    it "reads as an empty list for an unknown user, without storing it" do
      reviewed = VolunteerHour.reviewed_for([ann.id])
      expect(reviewed[0]).to eq([])
      expect(reviewed.keys).to eq([ann.id])
    end

    it "reads as an empty list for a user with only pending hours" do
      create(:volunteer_hour, user: create(:user), approval: nil)
      only_pending = VolunteerHour.last.user_id
      expect(VolunteerHour.reviewed_for([only_pending])[only_pending]).to eq([])
    end

    it "loads each hour's task with the hours, in one query" do
      reviewed = nil
      queries = capture_queries(ignore: %w[SCHEMA], cached: true) do
        reviewed = VolunteerHour.reviewed_for([ann.id, bob.id, cy.id])
      end
      expect(queries.size).to eq(2)
      expect(reviewed[ann.id].map { |hour| hour.association(:volunteer_task).loaded? }).to all(be(true))
      expect(reviewed[ann.id].map { |hour| hour.volunteer_task.title }).to eq(["task b", "task a"])
    end
  end

  describe "model methods" do
    context "#create_volunteer_hour_from_approval" do
      it "should create volunteer hour" do
        user = create(:user, :volunteer_with_volunteer_program)
        task = create(:volunteer_task)
        expect {
          VolunteerHour.create_volunteer_hour_from_approval(
            task.id,
            user.id,
            task.hours,
            Time.zone.parse("2026-03-02 10:00")
          )
        }.to change(VolunteerHour, :count).by(1)
      end
    end
  end
end

# Chunk 13 characterization.
RSpec.describe VolunteerHour, "state and defaults", type: :model do
  let(:user) { create(:user, :volunteer_with_volunteer_program) }
  let(:task) { create(:volunteer_task) }

  it "saves award hours of any length (awards take the task's hours)" do
    expect(VolunteerHour.create_volunteer_hour_from_approval(task.id, user.id, 36, Time.current)).to be_persisted
    expect(VolunteerHour.create_volunteer_hour_from_approval(task.id, user.id, 0, Time.current)).to be_persisted
  end

  it "requires a volunteer task that exists but the default context does not limit total_time: negative hours are saved" do
    expect(VolunteerHour.new(user: user, volunteer_task_id: 0, total_time: -2)).not_to be_valid
    expect { VolunteerHour.create!(user: user, volunteer_task: task, total_time: -2, date_of_task: Date.current) }.to change(VolunteerHour, :count).by(1)
  end

  it "defaults total_time to 0 and approval to nil" do
    hour = VolunteerHour.create!(user: user, volunteer_task: task, date_of_task: Date.current)
    expect([hour.total_time, hour.approval]).to eq([0, nil])
  end

  it "rounds total_time to 2 decimals and raises RangeError beyond precision 9" do
    expect(VolunteerHour.create!(user: user, volunteer_task: task, total_time: 0.125, date_of_task: Date.current).total_time).to eq(0.13)
    expect { VolunteerHour.create!(user: user, volunteer_task: task, total_time: 10**8, date_of_task: Date.current) }.to raise_error(ActiveRecord::RangeError)
  end

  it "requires a volunteer task in the model and a user at the database level only" do
    expect { VolunteerHour.create!(volunteer_task: task, date_of_task: Date.current) }.to raise_error(ActiveRecord::NotNullViolation)
    expect { VolunteerHour.create!(user: user, date_of_task: Date.current) }.to raise_error(ActiveRecord::RecordInvalid, /Volunteer task/)
  end

  it "requires date_of_task" do
    hour = build(:volunteer_hour, date_of_task: nil)
    expect(hour).not_to be_valid
    expect(hour.errors[:date_of_task]).to be_present
    expect(build(:volunteer_hour, date_of_task: Date.current)).to be_valid
  end

  describe ".create_volunteer_hour_from_approval(task_id, user_id, hours, date)" do
    it "creates an approved hour with the arguments in that order" do
      hour = VolunteerHour.create_volunteer_hour_from_approval(task.id, user.id, 4.5, Time.current)
      expect(hour).to be_persisted
      expect(hour.attributes.values_at("volunteer_task_id", "user_id", "approval")).to eq([task.id, user.id, true])
      expect(hour.total_time).to eq(4.5)
    end

    it "dates the hour with the date it is given" do
      worked = Time.zone.parse("2026-01-15 09:30")
      hour = VolunteerHour.create_volunteer_hour_from_approval(task.id, user.id, 1, worked)
      expect(hour.reload.date_of_task).to eq(worked)
    end

    it "does not create an hour without a date" do
      expect { VolunteerHour.create_volunteer_hour_from_approval(task.id, user.id, 1, nil) }
        .not_to change(VolunteerHour, :count)
    end

    it "raises NotNullViolation (not a soft failure) when the user id is missing" do
      expect { VolunteerHour.create_volunteer_hour_from_approval(task.id, nil, 1, Time.current) }
        .to raise_error(ActiveRecord::NotNullViolation)
    end
  end

  it "feeds User#get_total_hours from approved hours only" do
    create(:volunteer_hour, :approved1, user: user)
    create(:volunteer_hour, :not_processed, user: user)
    create(:volunteer_hour, :not_approved1, user: user)
    expect(user.get_total_hours).to eq(10)
  end
end
