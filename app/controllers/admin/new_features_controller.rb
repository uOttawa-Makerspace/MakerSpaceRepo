# frozen_string_literal: true

module Admin
  # "New features": who has the new look of the admin calendar (NewLook), and what is decided for everyone.
  # Turning a look off for everyone is asked first: the request without confirmed= only shows the question.
  class NewFeaturesController < AdminAreaController
    layout "admin_area"

    def index
      @look = NewLook.new(:calendar)
      @everyone = @look.everyone
      load_list
    end

    def update
      look = NewLook.find(params[:id])
      state = params.expect(:state)
      return head :bad_request unless NewLook::STATES.include?(state)

      decide(look, state)
    end

    private

    def decide(look, state)
      if unconfirmed_off?(look, state)
        redirect_to admin_new_features_path(ask: look.name), status: :see_other
      else
        look.everyone = state
        # the card puts the focus on the button of this state
        flash[:decided] = look.name
        redirect_to admin_new_features_path, status: :see_other
      end
    end

    def load_list
      @roster = @look.roster
      @query = search_text
      @found = named(@roster)
      @show = params[:show].presence_in(["new"])
      @listed = @show ? @found.select(&:on?) : @found
      @asking = params[:ask] == @look.name && @everyone != "off"
    end

    def unconfirmed_off?(look, state) = state == "off" && look.everyone != "off" && params[:confirmed].blank?

    # As text, and without the NUL bytes the database refuses; a list or a hash is no search.
    def search_text = params[:q].is_a?(String) ? params[:q].delete("\u0000") : ""

    # The rows the name searched for finds; a blank search keeps every row.
    def named(rows)
      found = @look.people.matching_picker_text(@query, current_user).ids.to_set
      rows.select { |person| found.include?(person.user.id) }
    end
  end
end
