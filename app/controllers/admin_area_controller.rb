# frozen_string_literal: true

class AdminAreaController < SessionsController
  include AdminOnly
  require_authorization

  before_action :current_user
  before_action :ensure_admin
end
