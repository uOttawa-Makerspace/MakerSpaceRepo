# frozen_string_literal: true

require "rails_helper"

# End-to-end training journey: the trainee takes an exam of a training session
# in the browser (answers are saved by the page JS), finishes it, passes and sees
# the certification on the profile. The session page does not offer Send Exams
# for now, so the exam is issued here as the send action would issue it.
RSpec.describe "Journey: training exam", type: :system do
  include TrainingSpecHelpers

  let!(:fx) { build_exam_fixture(level: "Beginner", question_count: 3) }
  let(:user) { fx[:user] }
  let(:staff) { fx[:trainer] }

  before do
    ActionMailer::Base.deliveries.clear
  end

  def answer_all(correct:)
    fx[:questions].each do |q|
      target = correct ? q[:correct] : q[:wrongs].first
      find("label[for='#{target.id}']").click
      # the page JS posts the answer; wait for it to be stored
      expect(page).to have_css("input[id='#{target.id}']:checked", visible: :all)
    end
    wait_until { ExamResponse.count == fx[:questions].size }
  end

  def issue_exam
    exam = create(:exam, user: user, training_session: fx[:session], status: Exam::STATUS[:not_started])
    fx[:questions].each { |q| ExamQuestion.create!(exam: exam, question: q[:question]) }
    exam
  end

  it "trainee takes an exam and passes -> certification on the profile" do
    as_actor(:staff) do
      log_in_as(staff, to: staff_training_session_path(fx[:session]))
      expect(page).to have_button("Certify")
      expect(page).to have_no_button("Send Exams")
      audit_accessibility("staff training session")
    end
    exam = issue_exam

    as_actor(:user) do
      log_in_as(user, to: exams_path)
      expect(page).to have_css("tr", text: "not started".capitalize)
      click_link "Start Exam"
      expect(page).to have_current_path(exam_path(exam))
      answer_all(correct: true)
      accept_confirm_click "Finish Exam"
      expect(page).to have_current_path(exams_path)
      expect_flash("Score: 100. You passed the exam.")
      expect(page).to have_css("tr", text: "Passed")
    end
    expect(exam.reload.status).to eq("passed")
    expect(exam.score).to eq(100)
    cert = Certification.where(user_id: user.id, training_session_id: fx[:session].id).last
    expect(cert).to be_present
    expect(cert.level).to eq("Beginner")
    finishing = deliver_mail.select { |m| m.to == [user.email] }.last
    expect(finishing.subject).to be_present

    as_actor(:user) do
      visit user_path(user.username)
      expect(page).to have_text(fx[:training].localized_name)
      expect(page).to have_css("a[href='/badges/#{cert.share_token}']", visible: :all)
    end
  end

  it "does nothing when the confirmation is dismissed (Certify, Finish Exam)" do
    as_actor(:staff) do
      log_in_as(staff, to: staff_training_session_path(fx[:session]))
      dismiss_confirm_click "Certify"
      expect(page).to have_current_path(staff_training_session_path(fx[:session]))
    end
    expect(Certification.count).to eq(0)

    exam = create(:exam, user: user, training_session: fx[:session])
    fx[:questions].each { |q| ExamQuestion.create!(exam: exam, question: q[:question]) }
    as_actor(:user) do
      log_in_as(user, to: exam_path(exam))
      dismiss_confirm_click "Finish Exam"
      expect(page).to have_current_path(exam_path(exam))
    end
    expect(exam.reload.status).to eq("incomplete")
  end

  it "a failed exam shows the failure notice, no certification, and a retake is issued" do
    exam = issue_exam
    as_actor(:user) do
      log_in_as(user, to: exam_path(exam))
      answer_all(correct: false)
      accept_confirm_click "Finish Exam"
      expect_flash("Score: 0. You failed the exam.")
    end
    expect(exam.reload.status).to eq("failed")
    expect(Certification.where(user_id: user.id)).to be_empty
    expect(user.exams.where(training_session_id: fx[:session].id).count).to eq(2)
  end
end
