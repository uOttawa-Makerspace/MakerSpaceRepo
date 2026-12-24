require "rails_helper"

RSpec.describe TrainingSession, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  describe "editing once certifications are awarded" do
    let(:open_session) { create(:training_session, level: "Beginner") }
    let(:awarded_session) { create(:training_session_with_certifications, level: "Beginner").reload }
    let(:other_training) { create(:training) }

    def edit(session, attributes)
      session.assign_attributes(attributes)
      session.save(context: :session_edit)
    end

    it "does not apply the lock to writes that are not edits of the session" do
      new_trainer = create(:user, :staff)
      expect(awarded_session.update(user: new_trainer)).to be(true)
      expect(awarded_session.reload.user).to eq(new_trainer)
    end

    it "is editable while no certification was awarded" do
      expect(open_session).to be_editable
      expect(edit(open_session, level: "Advanced", training: other_training)).to be(true)
      expect(open_session.reload.level).to eq("Advanced")
    end

    it "is not editable once it awarded a certification, even a demoted one" do
      expect(awarded_session).not_to be_editable
      awarded_session.certifications.each { |cert| cert.update!(active: false) }
      expect(awarded_session.reload).not_to be_editable
    end

    it "refuses a new training, level or instructor and keeps the stored values" do
      before = awarded_session.attributes.slice("training_id", "level", "user_id")
      expect(edit(awarded_session, level: "Advanced")).to be(false)
      expect(awarded_session.errors.full_messages.to_sentence).to include("cannot be changed once the session has awarded")
      expect(edit(awarded_session.reload, training: other_training)).to be(false)
      expect(edit(awarded_session.reload, user: create(:user, :staff))).to be(false)
      expect(awarded_session.reload.attributes.slice("training_id", "level", "user_id")).to eq(before)
      expect(awarded_session.certifications.map(&:level).uniq).to eq(["Beginner"])
    end

    it "still accepts the other fields" do
      expect(edit(awarded_session, course: "Some course")).to be(true)
      expect(awarded_session.reload.course).to eq("Some course")
    end

    it "reports whether an attribute set touches a locked field" do
      expect(awarded_session.locked_change?("level" => "Advanced")).to be(true)
      expect(awarded_session.locked_change?("level" => "Beginner")).to be(false)
      expect(awarded_session.locked_change?(course: "x")).to be(false)
      expect(open_session.locked_change?("level" => "Advanced")).to be(false)
    end
  end

  describe "Association" do
    context "has_and_belong_to_many" do
      it { should have_and_belong_to_many(:users) }
    end

    context "belongs_to" do
      it do
        expect(TrainingSession.reflect_on_association(:training).macro).to eq(
          :belongs_to
        )
      end
      it do
        expect(TrainingSession.reflect_on_association(:user).macro).to eq(
          :belongs_to
        )
      end
      it do
        expect(TrainingSession.reflect_on_association(:space).macro).to eq(
          :belongs_to
        )
      end
      it do
        expect(
          TrainingSession.reflect_on_association(:course_name).macro
        ).to eq(:belongs_to)
      end
    end

    context "has_many" do
      it { should have_many(:certifications) }
      it { should have_many(:exams) }
      it { should have_many(:awarded_certifications).dependent(:restrict_with_error) }
      it { should have_many(:exams).dependent(:restrict_with_error) }
      let(:deleted_refusal) { "This training session has awarded certifications or has exams, so it cannot be deleted." }

      it "refuses to be deleted while it has certifications, keeping them" do
        training_session = create(:training_session_with_certifications)
        expect { training_session.destroy }.not_to change { [TrainingSession.count, Certification.count] }
        expect(training_session.errors.full_messages).to eq([deleted_refusal])
      end
      it "refuses to be deleted when its only certification is demoted" do
        training_session = create(:training_session)
        cert = create(:certification, training_session: training_session, training: training_session.training)
        cert.update!(active: false)
        expect { training_session.destroy }.not_to change { [TrainingSession.count, Certification.unscoped.count] }
        expect(training_session.errors.full_messages).to eq([deleted_refusal])
      end
      it "refuses to be deleted while it has exams, keeping them" do
        training_session = create(:training_session_with_exams)
        expect { training_session.destroy }.not_to change { [TrainingSession.count, Exam.count] }
        expect(training_session.errors.full_messages).to eq([deleted_refusal])
      end
      it "explains the refusal in French" do
        training_session = create(:training_session_with_exams)
        training_session.destroy
        I18n.with_locale(:fr) do
          expect(training_session.errors.full_messages).to eq(
            ["Cette séance de formation a délivré des certifications ou a des examens, elle ne peut donc pas être supprimée."]
          )
        end
      end
      it "is deleted when it has no certifications or exams" do
        training_session = create(:training_session)
        expect { training_session.destroy }.to change(TrainingSession, :count).by(-1)
      end
    end
  end

  describe "Validations" do
    context "presence and uniqueness" do
      subject { create(:training_session) }
      it do
        should validate_presence_of(:training).with_message(
                 "is required"
               )
      end
      it do
        should validate_presence_of(:level).with_message("is required")
      end
    end
  end

  describe "Methods" do
    before(:each) do
      TrainingSession.destroy_all
      
      freeze_time
      @training_session =
        create(:training_session, created_at: Date.yesterday.end_of_day)
      3.times { create(:training_session, created_at: Date.current.end_of_day) }
    end

    context "#completed?" do
      it "should return false" do
        expect(@training_session.completed?).to eq(false)
      end

      it "should return true" do
        training_session = create(:training_session_with_certifications)
        expect(training_session.completed?).to eq(true)
      end
    end

    context "#questions_at_level?" do
      it "is true only when the training has a question at the session's level" do
        session = create(:training_session, level: "Intermediate")
        expect(session.questions_at_level?).to be(false)
        session.training.questions << create(:question, level: "Advanced")
        expect(session.questions_at_level?).to be(false)
        session.training.questions << create(:question, level: "Intermediate")
        expect(session.questions_at_level?).to be(true)
      end
    end

    context "#check_course" do
      it "should return course as nil" do
        training_session = build(:training_session, course: "no course")
        training_session.send(:check_course)
        expect(training_session.course).to eq(nil)
      end

      it "should not return course as nil" do
        training_session = build(:training_session, course: "GNG2101")
        training_session.send(:check_course)
        expect(training_session.course).to eq("GNG2101")
      end
    end
  end

  describe "Chunk 12: validations and filters" do
    it "requires a staff/admin trainer, training, level and space" do
      ts = TrainingSession.new(user: create(:user, :regular_user), level: "")
      expect(ts).not_to be_valid
      expect(ts.errors[:user]).to include("The trainer must be staff")
      expect(ts.errors.full_messages)
        .to include("The trainer must be staff", "Training is required", "Level is required")
      expect(ts.errors[:training]).to include("is required")
      expect(ts.errors[:level]).to include("is required")
      expect(ts.errors[:space]).to be_present
    end

    it "accepts staff and admin trainers" do
      %i[staff admin].each do |role|
        expect(build(:training_session, user: create(:user, role), level: "Beginner")).to be_valid
      end
    end

    it "refuses a level outside the vocabulary on every write, with a message" do
      session = build(:training_session, level: "Wizard")
      expect(session).not_to be_valid
      expect(session.errors.full_messages_for(:level)).to eq(["Level must be one of Beginner, Intermediate, Advanced"])
      expect(session.valid?(:session_edit)).to be(false)
      expect(build(:training_session, level: "General")).not_to be_valid
    end

    it "by_status completed / not_completed follows the certifications" do
      done = create(:training_session, level: "Beginner")
      open_one = create(:training_session, level: "Beginner")
      create(:certification, training_session: done, training: done.training)
      expect(TrainingSession.by_status("completed")).to eq([done])
      expect(TrainingSession.by_status("not_completed")).to eq([open_one])
    end

    it "filter_by_date_range 30_days excludes older sessions; unknown ranges mean all" do
      old = create(:training_session, level: "Beginner")
      old.update_columns(created_at: 40.days.ago)
      fresh = create(:training_session, level: "Beginner")
      expect(TrainingSession.filter_by_date_range("30_days")).to eq([fresh])
      expect(TrainingSession.filter_by_date_range("all")).to match_array([old, fresh])
    end

    it "lists the years from the first session of all sessions, also when called on a narrower list" do
      travel_to Time.zone.local(2026, 6, 20, 12) do
        create(:training_session, level: "Beginner").update_columns(created_at: Time.zone.local(2024, 12, 31, 23, 0))
        expect(TrainingSession.where(id: -1).listed_years).to eq(%w[2026 2025 2024])
      end
    end

    it "reads the first year in Toronto time: just after midnight UTC on New Year's Day is still the old year" do
      travel_to Time.zone.local(2026, 6, 20, 12) do
        create(:training_session, level: "Beginner", created_at: Time.utc(2026, 1, 1, 3, 0))
        expect(TrainingSession.listed_years).to eq(%w[2026 2025])
      end
    end

    it "reads the first year at the edge of New Year's Day in Toronto time" do
      travel_to Time.zone.local(2026, 6, 20, 12) do
        create(:training_session, level: "Beginner", created_at: Time.utc(2025, 1, 1, 5, 0))
        expect(TrainingSession.listed_years).to eq(%w[2026 2025])
      end
      TrainingSession.destroy_all
      travel_to Time.zone.local(2026, 6, 20, 12) do
        create(:training_session, level: "Beginner", created_at: Time.utc(2025, 1, 1, 4, 59))
        expect(TrainingSession.listed_years).to eq(%w[2026 2025 2024])
      end
    end

    it "offers only the current year when there are no sessions" do
      travel_to Time.zone.local(2026, 6, 20, 12) do
        expect(TrainingSession.listed_years).to eq(%w[2026])
      end
    end

    it "offers only the current year when the first session is from a later year than today" do
      travel_to Time.zone.local(2026, 6, 20, 12) do
        create(:training_session, level: "Beginner", created_at: Time.zone.local(2027, 2, 1))
        expect(TrainingSession.listed_years).to eq(%w[2026])
      end
    end

    it "orders by updated_at desc by default and filters by trainer and training" do
      a = create(:training_session, level: "Beginner", updated_at: 1.minute.ago)
      b = create(:training_session, level: "Beginner")
      expect(TrainingSession.all.first).to eq(b)
      expect(TrainingSession.by_trainers(a.user_id)).to eq([a])
      expect(TrainingSession.by_training(b.training_id)).to eq([b])
    end
  end

  describe "#certify_trainees! and the instructor" do
    let(:instructor) { create(:user, :staff) }
    let(:space) { create(:space) }
    let(:training) { create(:training, spaces: [space]) }
    let(:student) { create(:user, :regular_user) }
    let(:session) { create(:training_session, user: instructor, training: training, space: space, level: "Advanced") }

    it "never certifies the instructor, certifies the other trainees and flags self_skipped" do
      session.users << [instructor, student]
      result = nil
      expect { result = session.certify_trainees! }.to change(Certification, :count).by(1)
      expect(Certification.where(user_id: instructor.id).count).to eq(0)
      expect(Certification.where(user_id: student.id).pluck(:training_session_id, :level)).to eq([[session.id, "Advanced"]])
      expect(result.self_skipped).to be(true)
      expect(result.failed).to be_empty
      expect(result.duplicates).to eq(0)
      expect(result.certified?).to be(true)
    end

    it "applies to an admin instructor too" do
      admin = create(:user, :admin)
      s = create(:training_session, user: admin, training: training, space: space, level: "Beginner")
      s.users << [admin, student]
      result = s.certify_trainees!
      expect(Certification.where(user_id: admin.id).count).to eq(0)
      expect(Certification.where(user_id: student.id).count).to eq(1)
      expect(result.self_skipped).to be(true)
    end

    it "does not flag self_skipped when the instructor is not a trainee" do
      session.users << student
      result = session.certify_trainees!
      expect(result.self_skipped).to be(false)
      expect(Certification.where(user_id: student.id).count).to eq(1)
    end
  end

  describe "#certify_trainees! and deleted accounts" do
    let(:session) { create(:training_session, level: "Advanced") }
    let(:kept) { create(:user, :regular_user) }
    let(:gone) { create(:user, :regular_user) }
    let(:also_gone) { create(:user, :regular_user) }

    before do
      session.users << [kept, gone, also_gone]
      [gone, also_gone].each { |user| user.update_columns(deleted: true) }
    end

    def certified_ids = Certification.where(training_session: session).pluck(:user_id)

    it "leaves deleted accounts out, certifies the others and counts the ones left out" do
      result = TrainingSession.find(session.id).certify_trainees!

      expect(certified_ids).to eq([kept.id])
      expect([result.deleted_skipped, result.duplicates, result.certified?]).to eq([2, 0, true])
    end

    it "counts none when no account is deleted" do
      [gone, also_gone].each { |user| user.update_columns(deleted: false) }

      expect(TrainingSession.find(session.id).certify_trainees!.deleted_skipped).to eq(0)
    end

    it "adds only the restored account when certifying again" do
      TrainingSession.find(session.id).certify_trainees!
      gone.update_columns(deleted: false)

      expect { TrainingSession.find(session.id).certify_trainees! }.to change { certified_ids.sort }
        .from([kept.id]).to([kept.id, gone.id].sort)
    end
  end

  describe "#certify_trainees! when a certification cannot be saved" do
    let(:session) { create(:training_session, level: "Advanced") }
    let(:first) { create(:user, :regular_user) }
    let(:second) { create(:user, :regular_user) }
    let(:holder) { create(:user, :regular_user) }

    before do
      session.users << [first, second, holder]
      create(:certification, user: holder, training_session: session, training: session.training, level: "Advanced")
    end

    # Every trainee shares the session's level, so no real data makes only one of them fail: the
    # second trainee's save is refused at the model boundary instead.
    def refuse_certification_for(user)
      allow(Certification).to receive(:new).and_wrap_original do |original, **attributes|
        original.call(**attributes).tap do |cert|
          next unless cert.user_id == user.id

          allow(cert).to receive(:save) do
            cert.errors.add(:base, "It is locked")
            false
          end
        end
      end
    end

    it "names the refused trainees by username, however they were enrolled" do
      refused = %w[cy bob ada].map { |name| create(:user, :regular_user, username: name) }
      session.users = refused
      allow(Certification).to receive(:new).and_wrap_original do |original, **attributes|
        original.call(**attributes.merge(level: "Expert"))
      end

      expect(session.certify_trainees!.failed.map(&:username)).to eq(%w[ada bob cy])
    end

    it "still saves nothing when called inside a caller's transaction" do
      refuse_certification_for(second)
      expect { TrainingSession.transaction { session.certify_trainees! } }.not_to change(Certification, :count)
    end

    it "saves no certification, names the trainee and the reason, and still counts the holder as a duplicate" do
      refuse_certification_for(second)
      result = nil
      expect { result = session.certify_trainees! }.not_to change(Certification, :count)
      expect(result.certified?).to be(false)
      expect(result.failed).to eq([second])
      expect(result.reasons).to eq(second => "It is locked")
      expect(result.duplicates).to eq(1)
    end
  end

  describe "opening a session" do
    let(:space) { create(:space) }
    let(:training) { create(:training, spaces: [space]) }
    let(:staff) { create(:user, :staff) }
    let(:admin) { create(:user, :admin) }
    let(:attributes) { { user: staff, space: space, training: training, level: "Beginner" } }

    it "saves a session whose training is offered in its space" do
      session = TrainingSession.new(attributes)
      expect(session.open_by(staff)).to be(true)
      expect(session).to be_persisted
    end

    it "refuses a level that is not allowed, a training not offered in the space and a long course" do
      session = TrainingSession.new(attributes.merge(level: "Wizard", training: create(:training), course: "x" * 256))
      expect(session.open_by(staff)).to be(false)
      expect(session.errors.map(&:type)).to include(:not_allowed, :not_offered_in_space, :too_long)
      expect(session).not_to be_persisted
    end

    it "leaves these rules off when an existing session is edited or created without them" do
      session = create(:training_session, user: staff, level: "Beginner")
      expect(session.training.spaces).not_to include(session.space)
      expect(session.update_roster({ "level" => "Advanced" }, added: [], dropped: [], by: staff)).to be_saved
      expect(session.reload.level).to eq("Advanced")
    end

    it "lets an admin name any instructor and anyone else only themselves" do
      session = TrainingSession.new(attributes)
      expect(session.instructor_assignable_by?(admin)).to be(true)
      expect(session.instructor_assignable_by?(staff)).to be(true)
      expect(session.instructor_assignable_by?(create(:user, :staff))).to be(false)
    end

    it "saves nothing when the actor may not name the instructor" do
      expect(TrainingSession.new(attributes).open_by(create(:user, :staff))).to be(false)
      expect(TrainingSession.count).to eq(0)
    end
  end

  describe "#update_roster" do
    let(:trainer) { create(:user, :staff) }
    let(:session) { create(:training_session, user: trainer, level: "Beginner") }
    let(:kept) { create(:user) }
    let(:dropped) { create(:user) }
    let(:added) { create(:user) }

    before { session.users << [kept, dropped] }

    it "saves the fields, adds and removes users by username without duplicates, and links a course name" do
      course = create(:course_name, name: "Intro")
      result = session.update_roster(
        { "level" => "Advanced", "course" => "Intro" },
        added: [added.username, added.username, kept.username], dropped: [dropped.username], by: trainer
      )
      expect(result).to be_saved
      session.reload
      expect([session.level, session.course_name]).to eq(["Advanced", course])
      expect(session.users).to contain_exactly(kept, added)
    end

    it "deactivates the dropped trainee's certification of the session and keeps the row" do
      cert = create(:certification, user: dropped, training_session: session, training: session.training)
      expect(session.update_roster({}, added: [], dropped: [dropped.username], by: trainer)).to be_saved
      expect(Certification.unscoped.find(cert.id)).to have_attributes(active: false, demotion_staff: trainer)
    end

    # Each deactivation locks its member's row, so they are taken in the house order of locks: admins first, then
    # the others, each by id.
    it "deactivates the dropped trainees' certifications admins first, then by account" do
      later = create(:user)
      admin = create(:user, :admin)
      session.users << later << admin
      [dropped, later, admin].each do |user|
        create(:certification, user: user, training_session: session, training: session.training)
      end
      # Refused at the model boundary (as below), so the result names them in the order they were taken.
      allow_any_instance_of(Certification).to receive(:deactivate).and_return(false)
      User.where(id: dropped.id).update_all(updated_at: Time.current) # stored behind the later accounts
      read_rows_in_stored_order

      result = session.update_roster({}, added: [], dropped: [later, admin, dropped].map(&:username), by: trainer)

      expect(result.failed_certifications).to eq([admin, dropped, later])
    end

    # No stored certification can be made to refuse an update (the database and the model accept
    # every row they hold), so the one certification's deactivation is refused at the model boundary.
    def refuse_deactivation_of(cert)
      allow(cert).to receive(:deactivate) { cert.errors.add(:base, "It is locked") && false }
      allow(session).to receive(:certifications).and_return(session_certifications_yielding(cert))
    end

    def session_certifications_yielding(cert)
      Certification.where(training_session_id: session.id).tap do |held|
        allow(held).to receive(:find_by).and_wrap_original do |original, **conditions|
          conditions[:user_id] == cert.user_id ? cert : original.call(**conditions)
        end
      end
    end

    it "undoes the roster change and every deactivation when one dropped trainee's certification is refused" do
      other = create(:user)
      session.users << other
      good = create(:certification, user: other, training_session: session, training: session.training)
      bad = create(:certification, user: dropped, training_session: session, training: session.training)
      refuse_deactivation_of(bad)
      result = session.update_roster(
        { "course" => "Changed" }, added: [added.username], dropped: [other.username, dropped.username], by: trainer
      )
      expect(result).not_to be_saved
      expect(result.failed_certifications).to eq([dropped])
      expect(session.reload.users).to contain_exactly(kept, dropped, other)
      expect(session.course).not_to eq("Changed")
      expect(Certification.find(good.id)).to be_active
      expect(Certification.find(bad.id)).to be_active
    end

    it "still undoes everything when called inside a caller's transaction" do
      bad = create(:certification, user: dropped, training_session: session, training: session.training)
      refuse_deactivation_of(bad)
      TrainingSession.transaction do
        session.update_roster(
          { "course" => "Changed" }, added: [added.username], dropped: [dropped.username], by: trainer
        )
      end
      expect(session.reload.users).to contain_exactly(kept, dropped)
      expect(session.course).not_to eq("Changed")
      expect(Certification.find(bad.id)).to be_active
    end

    it "writes nothing when the session is invalid" do
      cert = create(:certification, user: dropped, training_session: session, training: session.training)
      result = session.update_roster({ "training_id" => 0 }, added: [added.username], dropped: [dropped.username], by: trainer)
      expect(result).not_to be_saved
      expect(session.errors).not_to be_empty
      expect(session.reload.users).to contain_exactly(kept, dropped)
      expect(Certification.find(cert.id)).to be_active
    end
  end

  describe "#editable_by?" do
    let(:trainer) { create(:user, :staff) }
    let(:session) { create(:training_session, user: trainer) }

    it "is true for the trainer and for an admin" do
      expect(session.editable_by?(trainer)).to be(true)
      expect(session.editable_by?(create(:user, :admin))).to be(true)
    end

    it "is false for other staff and for a guest" do
      expect(session.editable_by?(create(:user, :staff))).to be(false)
      expect(session.editable_by?(User.new)).to be(false)
    end

    it "is false for a guest when the session has no trainer" do
      expect(build(:training_session, user: nil).editable_by?(User.new)).to be(false)
    end
  end

  describe "list filters" do
    let!(:first_session) { create(:training_session, level: "Beginner") }
    let!(:second_session) { create(:training_session, level: "Beginner") }

    describe ".by_training" do
      it "keeps the sessions of the training" do
        expect(TrainingSession.by_training(second_session.training_id)).to eq([second_session])
      end

      it "keeps every session for a blank training" do
        expect(TrainingSession.by_training(nil)).to match_array([first_session, second_session])
        expect(TrainingSession.by_training("")).to match_array([first_session, second_session])
      end
    end

    describe ".by_trainers" do
      it "keeps the sessions of the trainer" do
        expect(TrainingSession.by_trainers(first_session.user_id)).to eq([first_session])
      end

      it "keeps every session for a blank trainer" do
        expect(TrainingSession.by_trainers(nil)).to match_array([first_session, second_session])
        expect(TrainingSession.by_trainers("")).to match_array([first_session, second_session])
      end
    end

    describe ".by_course" do
      let(:course) { CourseName.create!(name: "Model course") }

      before { second_session.update_columns(course_name_id: course.id) }

      it "keeps the sessions of the course" do
        expect(TrainingSession.by_course(course.id)).to eq([second_session])
      end

      it "keeps every session for a blank course" do
        expect(TrainingSession.by_course(nil)).to match_array([first_session, second_session])
        expect(TrainingSession.by_course("")).to match_array([first_session, second_session])
      end
    end

    describe ".by_status" do
      before { create(:certification, training_session: first_session, training: first_session.training) }

      it "keeps every session for a blank or unknown status" do
        [nil, "", "other"].each do |status|
          expect(TrainingSession.by_status(status)).to match_array([first_session, second_session])
        end
      end
    end

    describe ".filtered_by" do
      it "applies each filter that is present and ignores the rest" do
        create(:certification, training_session: first_session, training: first_session.training)
        expect(TrainingSession.filtered_by({})).to match_array([first_session, second_session])
        expect(TrainingSession.filtered_by(training: first_session.training_id, status: "completed")).to eq([first_session])
        expect(TrainingSession.filtered_by(trainers: first_session.user_id, status: "not_completed")).to be_empty
      end
    end
  end

  describe "#holder_ids" do
    let(:session) { create(:training_session, level: "Beginner") }
    let(:holder) { create(:user, :regular_user) }
    let(:gone) { create(:user, :regular_user) }
    let(:newcomer) { create(:user, :regular_user) }

    def certify(user)
      Certification.create!(user: user, training_session: session, level: "Beginner")
    end

    before do
      session.users << holder << gone << newcomer
      certify(holder)
      certify(gone)
      certify(create(:user, :regular_user))
      gone.update_columns(deleted: true)
    end

    it "is the set of enrolled users who hold the certificate, deleted accounts included" do
      expect(session.holder_ids).to eq(Set[holder.id, gone.id])
    end

    it "answers for the trainees the session already read, the ones its page lists" do
      listed = TrainingSession.find(session.id)
      listed.display_users.load
      late = create(:user, :regular_user)
      session.users << late
      certify(late)

      expect(listed.holder_ids).to eq(Set[holder.id, gone.id])
    end
  end
end
