# frozen_string_literal: true

class Admin::TrainingSessionsController < AdminAreaController
  layout "admin_area"
  before_action :training_session_params, only: [:update]
  before_action :training_session, only: %i[update destroy]

  def index
    date_range = params[:date_range].presence || "30_days"
    
    @sessions =
      TrainingSession.filter_by_date_range(date_range).left_outer_joins(
        :training,
        :user
      )

    if params[:start_date].present? && params[:end_date].present?
      @sessions =
        @sessions.between_dates_picked(params[:start_date], params[:end_date])
    end

    @sessions = @sessions.filtered_by(params)

    # Trainers with deleted accounts stay in the filter, so their old sessions can still be found.
    @trainers = User.including_deleted.joins(:training_sessions).distinct.order(:name)

    @course_names = CourseName.all.order(:name)

    #pagination
    @pagy, @sessions =
      pagy(@sessions.preload(:training, :user, :certifications, :users), limit: 20)
  end

  def update
    write_flash(@training_session, "errors.admin.training_sessions.not_updated",
                t("admin_area.training_sessions.flash.updated")) do
      @training_session.assign_attributes(training_session_params)
      @training_session.save(context: :session_edit)
    end
    redirect_back(fallback_location: root_path)
  end

  def destroy
    write_flash(@training_session, "errors.admin.training_sessions.not_deleted", t("admin_area.training_sessions.flash.deleted"), destroy: true) { @training_session.destroy }
    redirect_back(fallback_location: root_path)
  end

  private

  def training_session
    @training_session = TrainingSession.find(params[:id])
  end

  def training_session_params
    params
      .require(:training_session)
      .permit(:user_id)
      .reject { |_, v| v.blank? }
  end
end
