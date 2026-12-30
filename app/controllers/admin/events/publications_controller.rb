# frozen_string_literal: true

# Takes a published event back to draft and removes its Google copy.
class Admin::Events::PublicationsController < AdminAreaController
  include CalendarDialog

  def destroy
    event = Event.find(params[:event_id])
    copy = nil

    if event.unpublish(by: current_user) { |held| copy = held }
      Event.remove_from_google_later(copy)
      dialog_done(notice: "Event unpublished successfully.")
    else
      dialog_done(alert: validation_message(event, "failed_saves.event_unpublish"))
    end
  end
end
