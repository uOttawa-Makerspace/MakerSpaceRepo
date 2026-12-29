require "rails_helper"

RSpec.describe Exam, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:user).without_validating_presence }
      it { should belong_to(:training_session).without_validating_presence }
    end

    context "has_many" do
      it { should have_many(:exam_questions) }
      it "dependent destroy: should destroy exam_questions if destroyed" do
        exam = create(:exam_with_exam_questions)
        expect { exam.destroy }.to change { ExamQuestion.count }.by(-4)
      end
      it { should have_many(:questions) }
      it { should have_many(:exam_responses) }
    end

    context "has_one" do
      it { should have_one(:training) }
    end
  end

  describe "Constants" do
    context "types of status for exam" do
      it "should return failes" do
        expect(Exam::STATUS[:failed]).to eq("failed")
      end

      it "should return failes" do
        expect(Exam::STATUS[:passed]).to eq("passed")
      end

      it "should return failes" do
        expect(Exam::STATUS[:incomplete]).to eq("incomplete")
      end

      it "should return failes" do
        expect(Exam::STATUS[:not_started]).to eq("not started")
      end
    end

    context "score to pass exam" do
      it "should return the score that user needs to achieve to pass exam" do
        expect(Exam::SCORE_TO_PASS).to eq(68)
      end
    end
  end

  describe "Methods" do
    context "#calculate_score" do
      it "should calculate user score after finishing exam" do
        exam = create(:exam_with_exam_questions_and_exam_responses)
        expect(exam.calculate_score).to eq(100.0)
      end
    end

    context "#failed?" do
      it "should return true" do
        exam = create(:exam, status: Exam::STATUS[:failed])
        expect(exam.failed?).to eq(true)
      end

      it "should return false" do
        exam = create(:exam, status: Exam::STATUS[:passed])
        expect(exam.failed?).to eq(false)
      end
    end
  end

  describe "Chunk 12: scoring and pass rule" do
    let(:exam) { create(:exam) }

    def add_questions(count, correct:)
      count.times do |i|
        eq = ExamQuestion.create!(exam: exam, question: create(:question))
        ExamResponse.create!(exam_question: eq, correct: true) if i < correct
      end
    end

    it "scores correct responses over ALL exam questions, rounded, unanswered counting as wrong" do
      add_questions(3, correct: 2)
      expect(exam.calculate_score).to eq(67)
    end

    it "passes exactly at SCORE_TO_PASS (17/25 = 68) and fails just under (16/25 = 64)" do
      add_questions(25, correct: 17)
      expect(exam.calculate_score).to eq(68)
      expect(exam.calculate_score >= Exam::SCORE_TO_PASS).to be(true)
      ExamResponse.joins(:exam_question).where(exam_questions: { exam_id: exam.id }).first.destroy
      expect(exam.calculate_score).to eq(64)
    end

    it "ignores responses flagged correct: false" do
      eq = ExamQuestion.create!(exam: exam, question: create(:question))
      ExamResponse.create!(exam_question: eq, correct: false)
      expect(exam.calculate_score).to eq(0)
    end

    # an exam without questions scores 0 instead of dividing by zero
    it "scores 0 for an exam without questions" do
      expect(exam.calculate_score).to eq(0)
    end

    it "has the status vocabulary used by the controllers" do
      expect(Exam::STATUS.values).to eq(["not started", "incomplete", "passed", "failed"])
      expect(create(:exam).status).to eq("not started")
    end

    it "destroys its exam_questions but leaves exam_responses orphaned" do
      eq = ExamQuestion.create!(exam: exam, question: create(:question))
      ExamResponse.create!(exam_question: eq, correct: true)
      expect { exam.destroy }.to change(ExamQuestion, :count).by(-1).and change(ExamResponse, :count).by(0)
    end
  end

  describe ".issue!" do
    include TrainingSpecHelpers
    include ActiveSupport::Testing::TimeHelpers

    let(:exam_size) { $n_exams_question }

    it "creates an open exam of the session's training for three days with $n_exams_question questions" do
      fixture = build_exam_fixture(level: "Intermediate", question_count: exam_size + 2)
      travel_to Time.zone.local(2026, 6, 10, 12, 0, 0) do
        expect { expect(Exam.issue!(fixture[:user], fixture[:session])).to eq(exam_size) }
          .to change(Exam, :count).by(1)
        exam = Exam.order(:id).last
        expect(exam).to have_attributes(user: fixture[:user], training_session: fixture[:session],
                                        status: "not started", category: fixture[:training].name_en,
                                        expired_at: DateTime.now + 3.days)
        expect(exam.questions.pluck(:level).uniq).to eq(["Intermediate"])
        expect(exam.exam_questions.count).to eq(exam_size)
      end
    end

    it "takes every question there is when the pool is smaller" do
      fixture = build_exam_fixture(question_count: 2)
      expect(Exam.issue!(fixture[:user], fixture[:session])).to eq(2)
    end

    it "creates no exam and returns 0 when the training has no questions at the session's level" do
      fixture = build_exam_fixture(level: "Intermediate", question_count: 0)
      fixture[:training].questions << create(:question, level: "Beginner")
      expect { expect(Exam.issue!(fixture[:user], fixture[:session])).to eq(0) }.not_to change(Exam, :count)
    end
  end

  describe "#grade!" do
    include ActiveJob::TestHelper
    include TrainingSpecHelpers

    let(:fixture) { build_exam_fixture(level: "Advanced") }
    let(:user) { fixture[:user] }

    def exam_with(correct:, questions: fixture[:questions], **attributes)
      create(:exam, user:, training_session: fixture[:session], category: fixture[:training].name_en,
                    **attributes).tap do |exam|
        questions.each_with_index do |entry, i|
          eq = ExamQuestion.create!(exam:, question: entry[:question])
          ExamResponse.create!(exam_question: eq, answer: entry[:correct], correct: true) if i < correct
        end
      end
    end

    before { ActionMailer::Base.deliveries.clear }

    it "passes, stores the score and certifies the user at the session's level, mailing nobody" do
      exam = exam_with(correct: 3)
      expect { perform_enqueued_jobs { expect(exam.grade!).to eq(:passed) } }.to change(Certification, :count).by(1)
      expect(exam.reload).to have_attributes(status: "passed", score: 100)
      cert = Certification.order(:id).last
      expect([cert.user, cert.training_session, cert.level]).to eq([user, fixture[:session], "Advanced"])
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "fails under the pass mark and issues one retake, certifying nothing" do
      exam = exam_with(correct: 2)
      expect { expect(exam.grade!).to eq(:failed) }
        .to change(Exam, :count).by(1).and change(Certification, :count).by(0)
      expect(exam.reload).to have_attributes(status: "failed", score: 67)
      expect(Exam.where(user:).order(:id).last)
        .to have_attributes(status: "not started", training_session: fixture[:session])
    end

    it "issues no retake and says no attempts are left once the user has MAX_ATTEMPTS exams for the session" do
      exam_with(correct: 0, status: Exam::STATUS[:failed])
      retake = exam_with(correct: 0)
      expect { expect(retake.grade!).to eq(:failed_no_attempts_left) }.not_to change(Exam, :count)
      expect(retake.reload.status).to eq("failed")
    end

    it "counts only the user's exams of this session toward the attempts" do
      other_session = create(:training_session, training: fixture[:training], level: "Advanced")
      create(:exam, user:, training_session: other_session, status: Exam::STATUS[:failed])
      create(:exam, user:, training_session: other_session, status: Exam::STATUS[:failed])
      retake = exam_with(correct: 0)
      expect { expect(retake.grade!).to eq(:failed) }
        .to change { Exam.where(user:, training_session: fixture[:session]).count }.by(1)
    end

    it "issues no retake either when the user has more than MAX_ATTEMPTS exams for the session" do
      Exam::MAX_ATTEMPTS.times { exam_with(correct: 0, status: Exam::STATUS[:failed]) }
      retake = exam_with(correct: 0)
      expect { expect(retake.grade!).to eq(:failed_no_attempts_left) }.not_to change(Exam, :count)
    end

    it "keeps the certification the user already holds instead of adding another" do
      Certification.certify_user(fixture[:session].id, user.id, "Advanced")
      expect { expect(exam_with(correct: 3).grade!).to eq(:passed) }.not_to change(Certification, :count)
    end

    it "grades once: a second call changes nothing" do
      passed = exam_with(correct: 3)
      failed = exam_with(correct: 0).tap { |e| e.update!(user: create(:user, :regular_user)) }
      [passed, failed].each(&:grade!)
      expect { expect([passed.grade!, failed.grade!]).to eq(%i[not_open not_open]) }
        .not_to(change { [Certification.count, Exam.count, Exam.pluck(:id, :status, :score).sort] })
    end

    it "refuses an expired exam unless after_expiry is set" do
      exam = exam_with(correct: 3, expired_at: 1.minute.ago)
      expect(exam.grade!).to eq(:not_open)
      expect(exam.reload.status).to eq("not started")
      expect(exam.grade!(after_expiry: true)).to eq(:passed)
      expect(exam.reload.status).to eq("passed")
    end

    it "refuses a graded exam even after_expiry, changing nothing" do
      exam = exam_with(correct: 3)
      exam.grade!
      expect { expect(exam.grade!(after_expiry: true)).to eq(:not_open) }
        .not_to(change { [Certification.count, Exam.pluck(:id, :status, :score).sort] })
    end

    it "grades an incomplete exam after it expired when after_expiry is set" do
      exam = exam_with(correct: 3, status: Exam::STATUS[:incomplete], expired_at: 1.day.ago)
      expect(exam.grade!(after_expiry: true)).to eq(:passed)
    end

    it "grades an exam that has no expiry date" do
      exam = exam_with(correct: 3, expired_at: nil)
      expect(exam.expired?).to be(false)
      expect(exam.grade!).to eq(:passed)
    end

    it "leaves an exam without questions ungraded, with no retake" do
      exam = exam_with(correct: 0, questions: [])
      expect { expect(exam.grade!).to eq(:empty) }.not_to change(Exam, :count)
      expect(exam.reload).to have_attributes(status: "not started", score: nil)
    end

    it "keeps neither the certification nor the retake when the exam cannot be saved" do
      passed = exam_with(correct: 3)
      failed = exam_with(correct: 0).tap { |e| e.update!(user: create(:user, :regular_user)) }
      allow_any_instance_of(Exam).to receive(:update!).and_raise(ActiveRecord::RecordNotSaved, "boom")
      [passed, failed].each { |exam| expect { exam.grade! }.to raise_error(ActiveRecord::RecordNotSaved) }
      expect([Certification.count, Exam.count]).to eq([0, 2])
      expect([passed.reload.status, failed.reload.status]).to eq(["not started", "not started"])
    end

    it "keeps no grade and reports the error when the certification cannot be saved" do
      exam = exam_with(correct: 3)
      allow(Certification).to receive(:generate_share_token).and_return(nil)
      expect(Rails.error).to receive(:report)
        .with(an_instance_of(ActiveRecord::RecordInvalid),
              hash_including(handled: true, severity: :error, context: { exam_id: exam.id }))
      expect { expect(exam.grade!).to eq(:not_graded) }.not_to change(Certification, :count)
      expect(exam.reload).to have_attributes(status: "not started", score: nil)
    end

    it "fails the exam, issues no retake and reports it when the training has no questions at the level" do
      exam = exam_with(correct: 0)
      fixture[:training].questions.clear
      expect(Rails.error).to receive(:report).with(
        an_instance_of(Exam::RetakeNotIssued).and(having_attributes(message: /Exam #{exam.id} failed with no retake/)),
        hash_including(handled: true, severity: :error,
                       context: { exam_id: exam.id, training_session_id: fixture[:session].id })
      )
      expect { expect(exam.grade!).to eq(:failed_no_questions) }.not_to change(Exam, :count)
      expect(exam.reload).to have_attributes(status: "failed", score: 0)
    end

    describe "of a deleted account" do
      def delete_account! = user.update_columns(deleted: true)

      it "certifies a pass by the exam's user id" do
        exam = exam_with(correct: 3)
        delete_account!

        expect(exam.reload.grade!).to eq(:passed)
        expect(Certification.where(user_id: user.id).count).to eq(1)
      end

      it "issues no new exam for a fail with attempts left" do
        exam = exam_with(correct: 0)
        delete_account!

        expect { expect(exam.reload.grade!).to eq(:failed_account_deleted) }.not_to change(Exam, :count)
        expect(exam.reload).to have_attributes(status: "failed", score: 0)
      end

      it "counts only that account's exams of the session" do
        other = create(:user, :regular_user)
        2.times { create(:exam, user: other, training_session: fixture[:session]) }
        exam = exam_with(correct: 0)
        delete_account!

        expect(exam.reload.grade!).to eq(:failed_account_deleted)
      end

      it "says every attempt is used on the last one" do
        exam_with(correct: 0, status: Exam::STATUS[:failed])
        retake = exam_with(correct: 0)
        delete_account!

        expect(retake.reload.grade!).to eq(:failed_no_attempts_left)
      end
    end

    it "reports nothing when a failed retake is due no further exam, even with no questions left" do
      exam_with(correct: 0, status: Exam::STATUS[:failed])
      retake = exam_with(correct: 0)
      fixture[:training].questions.clear
      expect(Rails.error).not_to receive(:report)
      expect(retake.grade!).to eq(:failed_no_attempts_left)
    end
  end
end
