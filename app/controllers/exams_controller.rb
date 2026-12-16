class ExamsController < SessionsController
  before_action :current_user
  before_action :set_exam
  before_action :signed_in,
                only: %i[index show create_from_training create_for_single_user destroy finish_exam]
  before_action :grant_access, only: [:show]
  before_action :check_exam_status, only: [:show]
  before_action :only_admin_access, only: [:destroy]
  before_action :only_session_staff_access,
                only: %i[create_from_training create_for_single_user]
  before_action :require_question_pool,
                only: %i[create_from_training create_for_single_user]
  before_action :only_owner_access, :only_open_exam, only: [:finish_exam]

  # The message for an exam that Exam#grade! left ungraded, by its result.
  UNGRADED_ALERTS = { empty: "exams.flash.no_exam_questions", not_graded: "exams.flash.not_graded" }.freeze

  def index
    @pagy, @exams = pagy(current_user.exams.includes(:training).order(category: :desc), limit: 50)
  end

  def create_from_training
    users = @training_session.users.to_a
    counts = create_exams(users, @training_session)
    if counts.nil?
      flash[:alert] = I18n.t("exams.no_questions")
    elsif counts.any?
      send_exams(users, @training_session)
      flash[:notice] = I18n.t("exams.sent_to_all", count: counts.min)
    end
    redirect_to staff_dashboard_index_path(space_id: @training_session.space.id)
  end

  def create_for_single_user
    training_session = @training_session
    user = User.find(params[:user_id])
    counts = create_exams([user], training_session)
    if counts
      send_exams([user], training_session)
      flash[:notice] = I18n.t("exams.sent_to_user", name: user.name, count: counts.first)
    else
      flash[:alert] = I18n.t("exams.no_questions")
    end
    redirect_to staff_training_session_path(training_session.id)
  end

  def show
    # TODO: User cannot open new tab when clicking "Finish Exam"
    @exam = Exam.find(params[:id])
    if @exam.status == Exam::STATUS[:not_started] && @exam.user.eql?(current_user)
      @exam.update(status: Exam::STATUS[:incomplete])
    end
    @questions = @exam.questions.includes(images_attachments: :blob, answers: Answer::TEXTS)
    @responses = @exam.responses_by_question_id
  end

  def destroy
    exam = Exam.find(params[:id])
    write_flash(exam, "errors.training.exam_not_deleted", I18n.t("exams.flash.deleted")) { exam.destroy }
    redirect_to exams_path
  end

  def finish_exam
    result = @exam.grade!
    return reject_unopen_exam if result == :not_open
    return redirect_to exams_path, alert: I18n.t(UNGRADED_ALERTS[result]) if UNGRADED_ALERTS.key?(result)

    # Only the student is mailed here; exams:check_expired_exams also mails the session's staff member.
    # Queued, so a mail server that refuses the address cannot fail the request after the grade is saved.
    MsrMailer.finishing_exam(@exam.user, @exam, retake_possible: result != :failed_no_questions).deliver_later
    flash[:notice] = I18n.t("exams.flash.score.#{result}", score: @exam.score)
    redirect_to exams_path
  end

  private

  # Creates one exam per user and returns how many questions each got (an exam takes every
  # question available when the pool is smaller than the configured size). Returns nil, with
  # nothing saved, when any exam would have no questions.
  def create_exams(users, training_session)
    counts = nil
    Exam.transaction do
      counts = users.map { |user| Exam.issue!(user, training_session) }
      raise ActiveRecord::Rollback if counts.any?(&:zero?)
    end
    counts unless counts.any?(&:zero?)
  end

  def send_exams(users, training_session)
    users.each { |user| MsrMailer.send_exam(user, training_session).deliver_later }
  end

  def set_exam
    @exam = Exam.find_by(id: params[:id]) || Exam.new
  end

  def only_admin_access
    return if current_user.admin?
    flash[:alert] = I18n.t("exams.flash.no_access")
    redirect_to root_path
  end

  def only_session_staff_access
    @training_session = TrainingSession.find(params[:training_session_id])
    return if current_user.admin? || @training_session.user.eql?(current_user)
    flash[:alert] = I18n.t("exams.flash.no_access")
    redirect_to root_path
  end

  def require_question_pool
    return if @training_session.questions_at_level?
    flash[:alert] = I18n.t("exams.no_questions")
    redirect_to staff_training_session_path(@training_session.id)
  end

  def only_owner_access
    @exam = Exam.find(params[:exam_id])
    return if @exam.user.eql?(current_user)
    flash[:alert] = I18n.t("exams.flash.no_access")
    redirect_to root_path
  end

  def only_open_exam
    return if @exam.open_for_answers?
    reject_unopen_exam
  end

  def reject_unopen_exam
    flash[:alert] =
      if @exam.ungraded?
        I18n.t("exams.flash.expired")
      else
        I18n.t("exams.flash.cannot_finish_finished")
      end
    redirect_to exams_path
  end

  def grant_access
    return if @exam.user.eql?(current_user) || current_user.staff?
      flash[:alert] = I18n.t("exams.flash.no_access")
      redirect_to root_path
    
  end

  def check_exam_status
    # Staff reviewing a student's exam may look at it after it expired (read-only).
    return if @exam.ungraded? && !@exam.user.eql?(current_user)
    if !@exam.open_for_answers?
      flash[:alert] =
        if @exam.ungraded?
          I18n.t("exams.flash.expired")
        else
          I18n.t("exams.flash.cannot_open_finished")
        end
      redirect_to exams_path
    end
  end
end
