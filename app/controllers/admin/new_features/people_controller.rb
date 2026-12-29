# frozen_string_literal: true

module Admin
  module NewFeatures
    # PATCH /admin/new_features/:look/people/:id: an admin turns a look on or off for one of those who have the
    # page (NewLook#people), and returns to the list. Refused while an admin has decided for everyone.
    class PeopleController < AdminAreaController
      include LookChoosing

      def update
        look = NewLook.find(params[:new_feature_id])
        person = look.people.find(params[:id])
        return head :bad_request unless on_or_off?

        # the list puts the focus back on this person's switch
        flash[:switched] = person.id if choose_look(look, person)
        redirect_back_or_to admin_new_features_path, status: :see_other
      end
    end
  end
end
