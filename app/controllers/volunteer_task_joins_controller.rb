# frozen_string_literal: true

class VolunteerTaskJoinsController < SessionsController
  include VolunteerAreaAccess

  skip_authorization only: :remove,
                     reason: "#{Authorization::ROLLOUT_PENDING}checked inline (staff or the joined user)"
  before_action :signed_in
  before_action :volunteer_access, only: :create

  def create
    volunteer_join = VolunteerTaskJoin.new(volunteer_task_joins_params)
    volunteer_task = volunteer_join.volunteer_task
    if volunteer_task.volunteer_task_joins.joined.user_type_volunteer.count <
         volunteer_task.joins || current_user.staff?
      volunteer_join.user_id =
        if current_user.staff?
          params[:volunteer_task_join][:user_id] || current_user.id
        else
          current_user.id
        end
      volunteer_join.user_type = VolunteerTaskJoin.user_type_for(volunteer_join.user)
      if volunteer_join.save
        flash[:notice] = I18n.t("volunteer_area.flash.join_added")
        notify_joined(volunteer_task, volunteer_join)
      else
        flash[:alert] = volunteer_join.errors.full_messages.to_sentence
      end
    else
      flash[:alert] = I18n.t("volunteer_area.flash.join_full")
    end
    redirect_back(fallback_location: root_path)
  end

  def remove
    # TODO: Make this 'destroy' instead of 'remove'
    join_params =
      params.expect(volunteer_task_join: %i[user_id volunteer_task_id])
    user_id = join_params[:user_id]
    volunteer_task_id = join_params[:volunteer_task_id]
    unless current_user.staff? || user_id.to_s == current_user.id.to_s
      flash[:alert] = I18n.t("volunteer_area.flash.join_remove_refused")
      return redirect_back(fallback_location: root_path)
    end
    volunteer_task = VolunteerTask.find(volunteer_task_id)
    if volunteer_task.remove_user(user_id, by: current_user)
      flash[:notice] = I18n.t("volunteer_area.flash.join_removed")
    else
      flash[:alert] = volunteer_task.errors.full_messages.to_sentence
    end
    redirect_back(fallback_location: root_path)
  end

  private

  def notify_joined(volunteer_task, volunteer_join)
    staff_join =
      volunteer_task
        .volunteer_task_joins
        .joined
        .where("volunteer_task_joins.user_type = ? OR volunteer_task_joins.user_type = ?", "Staff", "Admin")
        .last
    staff_id = staff_join&.user&.id
    task_id = volunteer_task.id
    volunteer_id = volunteer_join.user_id
    MsrMailer.send_notification_to_staff_for_joining_task(task_id, volunteer_id, staff_id).deliver_later
    MsrMailer.send_notification_to_volunteer_for_joining_task(task_id, volunteer_id, staff_id).deliver_later
  end

  def volunteer_task_joins_params
    params.require(:volunteer_task_join).permit(:volunteer_task_id, :user_id)
  end
end
