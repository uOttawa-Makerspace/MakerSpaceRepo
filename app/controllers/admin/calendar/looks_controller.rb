# frozen_string_literal: true

module Admin
  module Calendar
    # PATCH /admin/calendar/look: an admin turns the new look of the admin calendar on or off for themselves
    # (NewLook) and returns to the address they were on. Refused while an admin has decided for everyone.
    class LooksController < AdminAreaController
      include LookChoosing

      def update
        return head :bad_request unless on_or_off?

        # a key the layout does not show: the calendar page says it above the calendar, which it scrolls to
        choose_look(NewLook.new(:calendar), current_user, refusal: :look_refused)
        redirect_to safe_back_to(params[:return_to]) || admin_calendar_index_path, status: :see_other
      end
    end
  end
end
