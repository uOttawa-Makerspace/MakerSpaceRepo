# frozen_string_literal: true

class StaffAreaController < SessionsController
  include StaffOnly
  require_authorization
  before_action :current_user, :default_space
  before_action :ensure_staff, except: %i[dismiss]
  helper_method :space_options

  private

  # The space the page works in: the saved space when the user may work in it, else the first space they may work
  # in (User#current_space). Nil when they may work in none.
  def default_space
    @space = current_user.current_space
  end

  # The spaces the user may work in as [name, id] pairs, read once and only by the pages and actions that show them.
  def space_options
    @space_options ||= current_user.workable_spaces.options
  end

  # For the actions that need @space: with no space to work in, the page says so (JSON and scripts get a 403).
  def require_space
    return if @space

    respond_to do |format|
      format.html { render "staff_dashboard/no_space", layout: true }
      format.json { render json: { error: I18n.t("common.no_assigned_spaces") }, status: :forbidden }
      format.any { head :forbidden }
    end
  end
end
