# frozen_string_literal: true

require "rails_helper"
require "rake"

# The exams:check_expired_exams cron is not scheduled, but
# the task is still runnable by hand; it must grade an expired open exam the
# way ExamsController#finish_exam does.
RSpec.describe "exams:check_expired_exams" do
  include ActiveJob::TestHelper
  include TrainingSpecHelpers
  include ActiveSupport::Testing::TimeHelpers

  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("exams:check_expired_exams")
  end

  let(:fixture) { build_exam_fixture(level: "Intermediate") }
  let(:student) { fixture[:user] }
  let(:training_session) { fixture[:session] }

  def expired_exam(correct_count:)
    exam = create(:exam, user: student, training_session: training_session, expired_at: 1.hour.ago,
                         status: Exam::STATUS[:incomplete], category: fixture[:training].name_en)
    fixture[:questions].each_with_index do |entry, i|
      eq = ExamQuestion.create!(exam: exam, question: entry[:question])
      ExamResponse.create!(exam_question: eq, answer: entry[:correct], correct: true) if i < correct_count
    end
    exam
  end

  def invoke_task
    task = Rake::Task["exams:check_expired_exams"]
    task.reenable
    task.invoke
  end

  def run_task
    perform_enqueued_jobs { invoke_task }
  end

  before { ActionMailer::Base.deliveries.clear }

  it "certifies a passing expired exam at the session's level" do
    exam = expired_exam(correct_count: 3)
    expect { run_task }.to change(Certification, :count).by(1)
    cert = Certification.last
    expect([cert.user, cert.training_session, cert.level]).to eq([student, training_session, "Intermediate"])
    expect(exam.reload).to have_attributes(status: "passed", score: 100)
  end

  it "fails an expired exam below the pass mark, certifies nothing and creates one retake" do
    exam = expired_exam(correct_count: 0)
    expect { run_task }.to change(Exam, :count).by(1).and change(Certification, :count).by(0)
    expect(exam.reload).to have_attributes(status: "failed", score: 0)
    expect(Exam.order(:id).last.exam_questions.count).to eq($n_exams_question)
  end

  # the task grades under a row lock, like finish_exam
  it "does not grade an exam that was graded after the task loaded it" do
    exam = expired_exam(correct_count: 3)
    allow_any_instance_of(Exam).to receive(:with_lock).and_wrap_original do |original, *args, &block|
      Exam.where(id: exam.id).update_all(status: Exam::STATUS[:failed], score: 0)
      original.call(*args, &block)
    end
    expect { run_task }.not_to change(Certification, :count)
    expect(exam.reload).to have_attributes(status: "failed", score: 0)
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  # update! rolls the grading back if the exam cannot be saved
  it "rolls back the certification and sends no email when the exam cannot be saved" do
    exam = expired_exam(correct_count: 3)
    allow_any_instance_of(Exam).to receive(:update).and_return(false)
    allow_any_instance_of(Exam).to receive(:update!).and_raise(ActiveRecord::RecordNotSaved, "boom")
    task = Rake::Task["exams:check_expired_exams"]
    task.reenable
    expect { task.invoke }.to raise_error(ActiveRecord::RecordNotSaved, "boom")
    expect(Certification.count).to eq(0)
    expect(ActionMailer::Base.deliveries).to be_empty
    expect(exam.reload.status).to eq("incomplete")
  end

  # an exam without questions used to abort the whole run
  it "skips an expired exam without questions and still grades the others" do
    empty = create(:exam, user: create(:user, :regular_user), training_session: training_session,
                          expired_at: 2.hours.ago, status: Exam::STATUS[:incomplete])
    exam = expired_exam(correct_count: 3)
    expect { run_task }.to output(/skipped exam #{empty.id}: it has no questions/).to_stderr
    expect(empty.reload.status).to eq("incomplete")
    expect(exam.reload.status).to eq("passed")
  end

  it "mails the student and the session's staff member once per graded exam" do
    expired_exam(correct_count: 3)
    run_task
    expect(ActionMailer::Base.deliveries.map { |m| [m.to, m.subject] }).to contain_exactly(
      [[student.email], "You finished your exam"],
      [[fixture[:trainer].email], "#{student.name.split.first.capitalize} finished an exam"]
    )
  end

  it "gives the retake of a failed expired exam the session's training, three days and no answers" do
    travel_to Time.zone.local(2026, 6, 10, 12, 0, 0) do
      expired_exam(correct_count: 0)
      run_task
      retake = Exam.order(:id).last
      expect(retake).to have_attributes(user: student, training_session: training_session, status: "not started",
                                        category: fixture[:training].name_en, score: nil)
      expect(retake.expired_at).to eq(DateTime.now + 3.days)
    end
  end

  it "creates no third exam when the failed expired exam was already the retake" do
    expired_exam(correct_count: 0)
    expired_exam(correct_count: 0)
    expect { run_task }.not_to change(Exam, :count)
    expect(Exam.where(user: student).pluck(:status)).to eq(%w[failed failed])
  end

  it "changes nothing and mails nobody when run a second time" do
    expired_exam(correct_count: 3)
    expired_exam(correct_count: 0).update!(user: create(:user, :regular_user))
    run_task
    ActionMailer::Base.deliveries.clear
    expect { run_task }.not_to(change { [Certification.count, Exam.count, Exam.pluck(:id, :status, :score).sort] })
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it "leaves an exam ungraded, mails nobody and still grades the others when its certification cannot be saved" do
    exam = expired_exam(correct_count: 3)
    other = expired_exam(correct_count: 0).tap { |e| e.update!(user: create(:user, :regular_user)) }
    allow(Certification).to receive(:generate_share_token).and_return(nil)
    expect { run_task }.to output(/could not grade exam #{exam.id}: the error was reported/).to_stderr
      .and change(Certification, :count).by(0)
    expect(exam.reload).to have_attributes(status: "incomplete", score: nil)
    expect(other.reload.status).to eq("failed")
    expect(ActionMailer::Base.deliveries.map(&:to)).not_to include([student.email])
  end

  it "fails an exam with no retake and mails the result when the training has no questions" do
    exam = expired_exam(correct_count: 0)
    fixture[:training].questions.clear
    expect { run_task }.not_to change(Exam, :count)
    expect(exam.reload).to have_attributes(status: "failed", score: 0)
    expect(ActionMailer::Base.deliveries.map(&:to)).to contain_exactly([student.email], [fixture[:trainer].email])
    student_mail = ActionMailer::Base.deliveries.find { |m| m.to == [student.email] }
    expect(CGI.unescapeHTML(student_mail.body.decoded)).to include("No retake could be sent")
    expect(CGI.unescapeHTML(student_mail.body.decoded)).not_to include("try one more time")
    staff_mail = ActionMailer::Base.deliveries.find { |m| m.to == [fixture[:trainer].email] }
    expect(CGI.unescapeHTML(staff_mail.body.decoded)).to include("No retake could be sent")
    expect(CGI.unescapeHTML(staff_mail.body.decoded)).not_to include("try one more time")
  end

  describe "a fail on the last attempt" do
    def last_attempt
      create(:exam, user: student, training_session:, status: Exam::STATUS[:failed], score: 0,
                    category: fixture[:training].name_en)
      expired_exam(correct_count: 0)
    end

    def mail_text(to)
      CGI.unescapeHTML(ActionMailer::Base.deliveries.find { |m| m.to == [to.email] }.body.decoded)
    end

    it "issues no retake and tells the member and staff that every attempt is used" do
      exam = last_attempt
      expect { run_task }.not_to change(Exam, :count)
      expect(exam.reload.status).to eq("failed")
      expect(mail_text(student)).to include("You have used all your attempts at this exam, so no more attempts " \
                                            "are available. Contact the Makerspace staff if you want to try again.")
      expect(mail_text(student)).not_to include("try one more time")
      expect(mail_text(student)).not_to include("for new exams")
      staff_text = mail_text(fixture[:trainer])
      expect(staff_text).to include("#{student.name.titleize} has used all their attempts at this exam, " \
                                    "so no retake was sent.")
      expect(staff_text).not_to include("try one more time")
      expect(staff_text).not_to include("No more actions are needed.")
    end

    it "words both mails in French for French recipients" do
      student.update!(locale: "fr")
      fixture[:trainer].update!(locale: "fr")
      last_attempt
      run_task
      expect(mail_text(student)).to include("Vous avez utilisé toutes vos tentatives pour cet examen. Aucune autre " \
                                            "tentative n'est donc possible.")
      expect(mail_text(student)).not_to include("première tentative")
      staff_text = mail_text(fixture[:trainer])
      expect(staff_text).to include("#{student.name.titleize} a utilisé toutes ses tentatives pour cet examen. " \
                                    "Aucune reprise n'a donc été envoyée.")
      expect(staff_text).not_to include("première tentative")
      expect(staff_text).not_to include("Vous n'avez rien d'autre à faire.")
    end
  end

  it "grades every exam and queues each mail on its own when one address cannot be delivered to" do
    first = expired_exam(correct_count: 3)
    later = expired_exam(correct_count: 3).tap { |e| e.update!(user: create(:user, :regular_user)) }
    allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_wrap_original do |original, mail|
      raise Net::SMTPFatalError, "mailbox unavailable" if mail.to == [student.email]
      original.call(mail)
    end
    expect { invoke_task }.to have_enqueued_mail(MsrMailer, :finishing_exam).twice
      .and have_enqueued_mail(MsrMailer, :exam_results_staff).twice
    expect([first.reload.status, later.reload.status]).to eq(%w[passed passed])
    expect { perform_enqueued_jobs }.to raise_error(Net::SMTPFatalError)
  end

  describe "an expired exam of a deleted account" do
    def later_exam
      expired_exam(correct_count: 3).tap { |exam| exam.update!(user: create(:user, :regular_user)) }
    end

    def staff_mail_text
      mail = ActionMailer::Base.deliveries.find do |m|
        m.to == [fixture[:trainer].email] && m.body.decoded.include?("(deleted account)")
      end
      CGI.unescapeHTML(mail.body.decoded)
    end

    it "grades and certifies a pass as for any account, mails staff only, and grades the later exams" do
      exam = expired_exam(correct_count: 3)
      later = later_exam
      student.update_columns(deleted: true)

      expect { run_task }.to change(Certification, :count).by(2)

      expect(exam.reload).to have_attributes(status: "passed", score: 100)
      expect(Certification.where(user_id: student.id).pluck(:level, :training_session_id))
        .to eq([["Intermediate", training_session.id]])
      expect(later.reload.status).to eq("passed")
      expect(ActionMailer::Base.deliveries.flat_map(&:to)).not_to include(student.email)
      expect(staff_mail_text).to include("#{student.name.titleize} (deleted account)")
    end

    it "grades a fail, issues no new exam, and grades the later exams" do
      exam = expired_exam(correct_count: 0)
      later = later_exam
      student.update_columns(deleted: true)

      expect { run_task }.not_to change(Exam, :count)

      expect(exam.reload).to have_attributes(status: "failed", score: 0)
      expect(later.reload.status).to eq("passed")
      expect(ActionMailer::Base.deliveries.flat_map(&:to)).not_to include(student.email)
      expect(staff_mail_text).to include("failed it", "No more actions are needed.")
      expect(staff_mail_text).not_to include("try one more time")
    end

    it "offers no other try in the French mail either" do
      fixture[:trainer].update!(locale: "fr")
      expired_exam(correct_count: 0)
      student.update_columns(deleted: true)

      run_task

      mail = ActionMailer::Base.deliveries.find { |m| m.to == [fixture[:trainer].email] }
      text = CGI.unescapeHTML(mail.body.decoded)
      expect(text).to include("a donc échoué à l'examen", "Vous n'avez rien d'autre à faire.")
      expect(text).not_to include("première tentative")
    end

    it "tells staff that every attempt is used when it was the last one" do
      create(:exam, user: student, training_session:, status: Exam::STATUS[:failed], score: 0,
                    category: fixture[:training].name_en)
      expired_exam(correct_count: 0)
      student.update_columns(deleted: true)

      expect { run_task }.not_to change(Exam, :count)

      expect(staff_mail_text).to include("has used all their attempts at this exam")
    end
  end

  it "leaves exams that have not expired alone" do
    exam = expired_exam(correct_count: 3)
    exam.update!(expired_at: 1.hour.from_now)
    expect { run_task }.not_to change(Certification, :count)
    expect(exam.reload.status).to eq("incomplete")
  end
end
