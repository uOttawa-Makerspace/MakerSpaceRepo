# frozen_string_literal: true

namespace :exams do
  desc "Check if exams are expired"
  task check_expired_exams: :environment do
    Exam
      .where(
        "expired_at < ? AND (status = ? OR status = ?)",
        DateTime.now,
        "not started",
        "incomplete"
      )
      .find_each do |exam|
        case (result = exam.grade!(after_expiry: true))
        when :empty
          # calculate_score divides by the question count: leave such an exam for staff to resend
          message = "exams:check_expired_exams skipped exam #{exam.id}: it has no questions"
          $stderr.puts message # rubocop:disable Style/StderrPuts -- warn prints nothing when Ruby warnings are off
          Rails.logger.warn message
        when :not_graded
          # grade! rolled the grade back and reported the error; the exam stays ungraded for the next run
          message = "exams:check_expired_exams could not grade exam #{exam.id}: the error was reported"
          $stderr.puts message # rubocop:disable Style/StderrPuts -- warn prints nothing when Ruby warnings are off
          Rails.logger.error message
        when :passed, :failed, :failed_no_questions
          # each mail is its own job, so an address that cannot be reached does not stop the run
          retake_possible = result != :failed_no_questions
          MsrMailer.finishing_exam(exam.user, exam, retake_possible:).deliver_later
          MsrMailer.exam_results_staff(exam.user, exam, retake_possible:).deliver_later
        end
      end
  end
end
