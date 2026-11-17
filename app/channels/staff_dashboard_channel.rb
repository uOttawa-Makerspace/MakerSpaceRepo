# Communicates with the staff dashboard via a websocket connection. Used to
# update the tables with any user activity
class StaffDashboardChannel < ApplicationCable::Channel
  # include Turbo::StreamsHelper

  def subscribed
    # tap-in modals carry names, emails and certifications: only staff who may work in the space
    space = Space.find_by(id: params[:space_id].to_s)
    return reject unless current_user&.staff? && space && current_user.can_work_in?(space)

    # stream_from takes a string as an argument
    # stream_for takes an object or a record
    stream_from "space_event_#{space.id}"
  end

  # The membership check for a tap has finished: notify the staff dashboard
  # with a modal about the person who tapped in. The tables are updated
  # separately, by broadcast_table_updates.
  def self.send_tap_in(user, space_id)
    ActionCable.server.broadcast(
      "space_event_#{space_id}",
      {
        add_user: {
          username: user.username,
          name: user.name,
          id: user.id,
          email: user.email,
          certification:
            Certification
              .joins(:training)
              .where(user_id: user.id)
              .pluck('trainings.name_en'),
          membership: user.has_active_membership?,
          expiration_date: user.active_membership&.end_date&.to_date,
          is_student: user.student?,
          signed_sheet: user.walk_in_safety_sheets.any?
        }
      }
    )
  end

  def self.send_tap_out(user, space_id)
    broadcast_table_updates(space_id)
  end

  # The signed-in table stream of a space in one language. The dashboard subscribes in its
  # page language, so a broadcast never replaces French rows with English ones.
  def self.table_stream(space_id, locale = I18n.locale)
    "signed_in_table_space_#{space_id}_#{locale}"
  end

  # Loads the rows once and renders them once per language, each to that language's stream.
  def self.broadcast_table_updates(space_id)
    # a space deleted meanwhile has no table to update
    space = Space.find_by(id: space_id)
    return unless space

    locals = table_locals(space)
    I18n.available_locales.each do |locale|
      I18n.with_locale(locale) do
        Turbo::StreamsChannel.broadcast_render_to(table_stream(space_id, locale), partial: 'staff_dashboard/table_broadcast', locals: locals)
      end
    end
  end

  # The rows of a space's tables, as the table broadcast partial reads them.
  def self.table_locals(space)
    {
      space: space,
      signed_in_users:
        space.including_walk_in_sheets(
          User
            .strict_loading
            .where(id: LabSession.active.where(space: space.id).select(:user_id))
            .includes(certifications: { training_session: %i[training user] })
            .includes(:lab_sessions)
        ).to_a,
      signed_out_users: space.recently_signed_out_users_with_history
    }
  end
end
