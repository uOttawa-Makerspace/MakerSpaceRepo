# frozen_string_literal: true

module VolunteerHours
  # An admin corrects the hours of one approved volunteer hour row.
  class CorrectionsController < SessionsController
    include AdminOnly

    require_authorization
    before_action :current_user
    before_action :ensure_admin
    before_action :with_volunteer_header
    before_action :set_volunteer_hour

    def new
      @hours = @volunteer_hour.total_time
    end

    def create
      return redirect_to_member(corrected_message) if correct_hours

      @hours = params[:hours].to_s
      render :new, status: :unprocessable_content
    end

    private

    def correct_hours
      @volunteer_hour.correct(params[:hours], seen: params[:seen], by: current_user)
    end

    def corrected_message
      key = @volunteer_hour.saved_change_to_total_time? ? "hours_corrected" : "hours_unchanged"
      # A flash is shown as HTML, and a task's title is free text.
      task = ERB::Util.html_escape(@volunteer_hour.volunteer_task.localized_title)
      t("volunteer_area.flash.#{key}", name: @member.name, task: task, hours: @volunteer_hour.total_time)
    end

    def redirect_to_member(notice)
      redirect_to volunteer_hour_per_user_volunteer_hours_path(query: @member.username), notice: notice
    end

    def set_volunteer_hour
      @volunteer_hour = VolunteerHour.find(params[:volunteer_hour_id])
      return authorization_denied unless @volunteer_hour.correctable_by?(current_user)

      @member = @volunteer_hour.member
    end
  end
end
