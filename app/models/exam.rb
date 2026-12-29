class Exam < ApplicationRecord
  include Ownable

  include DisplayUser

  belongs_to :user, optional: true
  display_user_for :user
  belongs_to :training_session, optional: true
  has_many :exam_questions, dependent: :destroy
  has_many :questions, through: :exam_questions
  has_many :exam_responses, through: :exam_questions
  has_one :training, through: :training_session

  STATUS = {
    not_started: "not started",
    incomplete: "incomplete",
    passed: "passed",
    failed: "failed"
  }.freeze

  SCORE_TO_PASS = 68
  # A user gets at most this many exams per training session: the first and one retake after a fail.
  MAX_ATTEMPTS = 2

  # Raised only to be reported (Rails.error.report): a failed exam was due a retake, but the training
  # has no questions at the session's level.
  class RetakeNotIssued < StandardError; end

  # Whether the user may open the exam: its owner, or staff and admins.
  def viewable_by?(user)
    owned_or_staffed_by?(user)
  end

  # Creates an exam of the session's training for the user, open for three days (72 hours), with up to
  # $n_exams_question random questions of the session's level. Returns the number of questions it holds;
  # creates nothing and returns 0 when the training has no questions at that level.
  def self.issue!(user, training_session)
    return 0 unless training_session.questions_at_level?

    exam = user.exams.create!(training_session:, category: training_session.training.name_en,
                              expired_at: DateTime.now + 3.days)
    ExamQuestion.create_exam_questions(exam.id, training_session.training_id, $n_exams_question,
                                       training_session.level)
  end

  # Grades the exam once, in one transaction under a row lock: stores its score and status, and on a pass
  # certifies the user at the session's level, on a fail issues a retake while the user has fewer than
  # MAX_ATTEMPTS exams for the session. Returns :passed, or :failed with a retake issued, when it graded
  # the exam now; :failed_no_attempts_left when it failed it on the user's last attempt (no retake is due);
  # :failed_account_deleted when it failed it and attempts are left but the account is deleted, which gets no
  # new exam;
  # :failed_no_questions when it failed it but could not issue the retake due because the training has
  # no questions at the session's level (that is reported, for staff to add questions); :not_open
  # when it is graded already (or expired, unless after_expiry is true) and :empty when it has no questions,
  # which is left ungraded (a fail would issue a retake). Returns :not_graded, with nothing saved and the
  # error reported, when a record of the grade (the certification) fails validation; the exam stays as it
  # was. Sends no mail: the caller mails after it returns.
  def grade!(after_expiry: false)
    result = with_lock do
      next :not_open unless gradable?(after_expiry:)
      next :empty if exam_questions.none?

      record_grade!(calculate_score)
    end
    report_retake_not_issued if result == :failed_no_questions
    result
  rescue ActiveRecord::RecordInvalid => e
    Rails.error.report(e, handled: true, severity: :error, context: { exam_id: id })
    :not_graded
  end

  def calculate_score
    all_questions = exam_questions.count
    return 0 if all_questions.zero?

    exam_responses_right = exam_responses.where(correct: true).count
    (exam_responses_right * 100.0 / all_questions).round
  end

  # The responses recorded for this exam, keyed by the id of the question they answer.
  def responses_by_question_id
    exam_responses.select("exam_responses.*, exam_questions.question_id AS question_id").index_by(&:question_id)
  end

  # An exam accepts answers and can be finished only until it is graded or expires.
  def open_for_answers?
    ungraded? && !expired?
  end

  def ungraded?
    status.in?([STATUS[:not_started], STATUS[:incomplete]])
  end

  def expired?
    expired_at.present? && expired_at.past?
  end

  def failed?
    status == "failed"
  end

  private

  def gradable?(after_expiry:)
    after_expiry ? ungraded? : open_for_answers?
  end

  def record_grade!(score)
    result = score < SCORE_TO_PASS ? :failed : :passed
    outcome = result == :passed ? certify_user : issue_retake
    update!(status: STATUS[result], score:)
    outcome
  end

  def certify_user
    Certification.certify_user(training_session.id, user_id, training_session.level)
    :passed
  end

  # :failed with a retake issued; :failed_no_attempts_left when the user has used every attempt,
  # :failed_account_deleted when the account is deleted (user is nil), or :failed_no_questions when a retake is
  # due but there are no questions to draw it from.
  def issue_retake
    return :failed_no_attempts_left if attempts_used_up?
    return :failed_account_deleted unless user

    Exam.issue!(user, training_session).zero? ? :failed_no_questions : :failed
  end

  def attempts_used_up?
    Exam.where(user_id: user_id, training_session_id: training_session.id).count >= MAX_ATTEMPTS
  end

  def report_retake_not_issued
    message = "Exam #{id} failed with no retake issued: training #{training_session.training_id} " \
              "has no #{training_session.level} questions"
    Rails.error.report(RetakeNotIssued.new(message), handled: true, severity: :error,
                                                     context: { exam_id: id, training_session_id: })
  end
end
