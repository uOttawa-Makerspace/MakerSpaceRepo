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

    context "not_processed" do
      it "should get the not_processed hours" do
        expect(VolunteerHour.not_processed.count).to eq(1)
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
    context "#was_approved?" do
      it "should be processed" do
        create(:volunteer_hour, :not_approved1)
        expect(VolunteerHour.last.was_processed?).to be_truthy
      end

      it "should not be processed" do
        create(:volunteer_hour, :not_processed)
        expect(VolunteerHour.last.was_processed?).to be_falsey
      end
    end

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

  it "saves in the default context without the hand-logged limits or the task check (awards take the task's hours)" do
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

  it "was_processed? is true for both approved and rejected" do
    expect(build(:volunteer_hour, :approved1).was_processed?).to be(true)
    expect(build(:volunteer_hour, :not_approved1).was_processed?).to be(true)
    expect(build(:volunteer_hour, :not_processed).was_processed?).to be(false)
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

  describe "#approvable_by?" do
    let(:subject_user) { create(:user, :regular_user) }
    let(:record) { create(:volunteer_hour, :not_processed, user: subject_user) }

    it "is refused for the person it belongs to" do
      expect(record.approvable_by?(subject_user)).to be(false)
    end

    it "is refused for an admin it belongs to" do
      admin = create(:user, :admin)
      expect(create(:volunteer_hour, :not_processed, user: admin).approvable_by?(admin)).to be(false)
    end

    it "is allowed for other staff" do
      expect(record.approvable_by?(create(:user, :staff))).to be(true)
    end

    it "is allowed for another admin" do
      expect(record.approvable_by?(create(:user, :admin))).to be(true)
    end

    it "is refused for a guest" do
      expect(record.approvable_by?(User.new)).to be(false)
    end
  end
end


RSpec.describe VolunteerHour, "#save_hand_logged", type: :model do
  let(:user) { create(:user, :volunteer_with_volunteer_program) }
  let(:task) { create(:volunteer_task) }

  describe "hand-logged hours (save_hand_logged)" do
    let(:reviewer) { create(:user, :staff) }

    before { create(:volunteer_task_join, :active, user: user, volunteer_task: task) }

    def attrs(overrides = {})
      { volunteer_task_id: task.id, date_of_task: Date.current, total_time: 2 }.merge(overrides)
    end

    it "refuses the person approving their own hours, with any spelling of yes, and stores nothing" do
      staff = create(:user, :staff)
      create(:volunteer_task_join, :active, user: staff, volunteer_task: task)
      %w[true 1 on yes TRUE t].each do |value|
        hour = VolunteerHour.new(user: staff)
        expect(hour.save_hand_logged(attrs(approval: value), by: staff)).to be(false)
        expect(hour.errors.full_messages).to eq(["You cannot approve your own volunteer hours; someone else must approve them."])
      end
      expect(VolunteerHour.count).to eq(0)
    end

    it "lets another person approve, and lets the owner decline or log without approval" do
      staff = create(:user, :staff)
      create(:volunteer_task_join, :active, user: staff, volunteer_task: task)
      expect(VolunteerHour.new(user: staff).save_hand_logged(attrs(approval: "1"), by: reviewer)).to be(true)
      expect(VolunteerHour.new(user: staff).save_hand_logged(attrs(approval: "false", total_time: 1), by: staff)).to be(true)
      expect(VolunteerHour.new(user: staff).save_hand_logged(attrs(total_time: 3), by: staff)).to be(true)
    end

    it "saves hours above 0 and up to 24 on a past or current day" do
      expect(VolunteerHour.new(user: user).save_hand_logged(attrs(total_time: 24), by: reviewer)).to be(true)
      expect(VolunteerHour.new(user: user).save_hand_logged(attrs(total_time: 0.01, date_of_task: 3.days.ago), by: reviewer)).to be(true)
    end

    it "refuses 0, negative, over 24 and missing hours" do
      [0, -1, 24.01, nil].each do |hours|
        hour = VolunteerHour.new(user: user)
        expect(hour.save_hand_logged(attrs(total_time: hours), by: reviewer)).to be(false)
        expect(hour.errors[:total_time]).to be_present
      end
    end

    it "refuses a date after today" do
      hour = VolunteerHour.new(user: user)
      expect(hour.save_hand_logged(attrs(date_of_task: Date.current + 1), by: reviewer)).to be(false)
      expect(hour.errors[:date_of_task]).to eq(["cannot be in the future"])
    end

    it "checks each field only when it changes, so a stored 36 hour or 0 hour approved row stays editable" do
      [36, 0].each do |stored|
        row = create(:volunteer_hour, user: user, volunteer_task: task, approval: true, total_time: stored, date_of_task: 5.days.ago)
        reloaded = VolunteerHour.find(row.id)
        expect(reloaded.total_time).to eq(stored)
        expect(reloaded.save_hand_logged({ date_of_task: 4.days.ago, approval: false }, by: reviewer)).to be(true)
        expect(reloaded.reload.total_time).to eq(stored)
        expect(reloaded.save_hand_logged({ total_time: 25 }, by: reviewer)).to be(false)
      end
    end

    it "refuses a task the user never joined, left or was removed from, and says so in English and French" do
      never = create(:volunteer_task)
      removed = create(:volunteer_task)
      create(:volunteer_task_join, :not_active, user: user, volunteer_task: removed)
      left = create(:volunteer_task)
      create(:volunteer_task_join, :left, user: user, volunteer_task: left)
      someone_elses = create(:volunteer_task)
      create(:volunteer_task_join, :active, user: create(:user, :volunteer_with_volunteer_program), volunteer_task: someone_elses)
      [never, removed, left, someone_elses].each do |other|
        hour = VolunteerHour.new(user: user)
        expect(hour.save_hand_logged(attrs(volunteer_task_id: other.id), by: reviewer)).to be(false)
        expect(hour.errors.full_messages).to eq(["Volunteer task is not a task this volunteer is on or has completed"])
      end
      I18n.with_locale(:fr) do
        hour = VolunteerHour.new(user: user)
        hour.save_hand_logged(attrs(volunteer_task_id: never.id), by: reviewer)
        expect(hour.errors[:volunteer_task_id]).to eq(["n'est pas une tâche à laquelle ce bénévole participe ou qu'il a terminée"])
      end
    end

    it "checks the task against the hour's owner and when the task changes" do
      other = create(:volunteer_task)
      row = create(:volunteer_hour, user: user, volunteer_task: task, total_time: 1)
      expect(row.save_hand_logged({ volunteer_task_id: other.id }, by: reviewer)).to be(false)
      expect(row.reload.volunteer_task_id).to eq(task.id)
      create(:volunteer_task_join, :active, user: user, volunteer_task: other)
      expect(row.save_hand_logged({ volunteer_task_id: other.id }, by: reviewer)).to be(true)
    end

    it "refuses a second identical pending hour, in English and French, but not a changed, reviewed or other person's one" do
      expect(VolunteerHour.new(user: user).save_hand_logged(attrs, by: reviewer)).to be(true)

      repeat = VolunteerHour.new(user: user)
      expect(repeat.save_hand_logged(attrs, by: reviewer)).to be(false)
      expect(repeat.errors.full_messages).to eq(["You already sent these hours for this task and day; they are awaiting review."])
      I18n.with_locale(:fr) do
        VolunteerHour.new(user: user).tap { |h| h.save_hand_logged(attrs, by: reviewer) }.errors[:base].first.then do |message|
          expect(message).to start_with("Vous avez déjà envoyé ces heures")
        end
      end

      expect(VolunteerHour.new(user: user).save_hand_logged(attrs(total_time: 3), by: reviewer)).to be(true)
      expect(VolunteerHour.new(user: user).save_hand_logged(attrs(date_of_task: 2.days.ago), by: reviewer)).to be(true)
      other = create(:user, :volunteer_with_volunteer_program)
      create(:volunteer_task_join, :active, user: other, volunteer_task: task)
      expect(VolunteerHour.new(user: other).save_hand_logged(attrs, by: reviewer)).to be(true)
      expect(VolunteerHour.new(user: user).save_hand_logged(attrs(approval: false), by: reviewer)).to be(true)
    end

    it "does not report another unique violation as a repeated submission" do
      hour = VolunteerHour.new(user: user)
      allow(hour).to receive(:save).and_raise(ActiveRecord::RecordNotUnique, 'duplicate key value violates unique constraint "some_other_index"')
      expect { hour.save_hand_logged(attrs, by: reviewer) }.to raise_error(ActiveRecord::RecordNotUnique, /some_other_index/)
      expect(hour.errors).to be_empty
    end

    it "lets a pending hour be saved again and refuses editing it into another pending hour" do
      first = VolunteerHour.new(user: user)
      first.save_hand_logged(attrs, by: reviewer)
      expect(VolunteerHour.find(first.id).save_hand_logged({ volunteer_task_id: task.id }, by: reviewer)).to be(true)
      second = VolunteerHour.new(user: user)
      second.save_hand_logged(attrs(total_time: 3), by: reviewer)
      expect(VolunteerHour.find(second.id).save_hand_logged({ total_time: 2 }, by: reviewer)).to be(false)
    end

    it "accepts a task the user has completed" do
      done = create(:volunteer_task)
      create(:volunteer_task_join, :completed, user: user, volunteer_task: done)
      expect(VolunteerHour.new(user: user).save_hand_logged(attrs(volunteer_task_id: done.id), by: reviewer)).to be(true)
    end

    it "leaves a stored hour on a task the user is no longer on editable in its other fields" do
      left = create(:volunteer_task)
      row = create(:volunteer_hour, user: user, volunteer_task: left, total_time: 1)
      expect(VolunteerHour.find(row.id).save_hand_logged({ total_time: 2 }, by: reviewer)).to be(true)
      expect(row.reload.volunteer_task_id).to eq(left.id)
    end

    it "leaves a stored future date alone while other fields change" do
      row = VolunteerHour.new(user: user, volunteer_task: task, total_time: 1, date_of_task: Date.current + 30)
      row.save!
      expect(VolunteerHour.find(row.id).save_hand_logged({ total_time: 2 }, by: reviewer)).to be(true)
    end

    # The unique index on pending hours answers a repeat with the same message, so these cases are
    # made to fail on another field (a future date) to show the repeat is caught by the check itself.
    context "with a pending hour already stored" do
      include ActiveSupport::Testing::TimeHelpers
      before { freeze_time }
      let(:day) { Date.current + 3 }
      let(:repeat_message) { "You already sent these hours for this task and day; they are awaiting review." }

      def stored_pending(overrides = {})
        defaults = { user: user, volunteer_task: task, date_of_task: day, total_time: 2.55 }
        VolunteerHour.create!(defaults.merge(overrides))
      end

      def errors_for(overrides = {})
        hour = VolunteerHour.new(user: user)
        submitted = attrs({ date_of_task: day, total_time: 2.55 }.merge(overrides))
        expect(hour.save_hand_logged(submitted, by: reviewer)).to be(false)
        hour.errors
      end

      it "reports the repeat together with the other errors" do
        stored_pending
        errors = errors_for
        expect(errors[:base]).to eq([repeat_message])
        expect(errors[:date_of_task]).to eq(["cannot be in the future"])
      end

      it "matches the hours as stored to two decimals" do
        stored_pending(total_time: 2.5)
        expect(errors_for(total_time: 2.5)[:base]).to eq([repeat_message])
        expect(errors_for(total_time: 2.55)[:base]).to be_empty
      end

      it "does not report a stored hour of another person, task, day or length" do
        other = create(:user, :volunteer_with_volunteer_program)
        other_task = create(:volunteer_task)
        stored_pending(user: other)
        stored_pending(volunteer_task: other_task)
        stored_pending(date_of_task: day + 1)
        stored_pending(total_time: 2.6)
        expect(errors_for[:base]).to be_empty
      end

      it "does not report a stored hour that was approved or rejected" do
        stored_pending(approval: true)
        stored_pending(approval: false)
        expect(errors_for[:base]).to be_empty
      end
    end
  end
end
