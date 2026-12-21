# frozen_string_literal: true

# Whether each outside service and background duty is set up and working, read from the app's own data and
# configuration (IntegrationHealth). Nothing here calls an outside service.
class Admin::IntegrationHealthsController < AdminAreaController
  layout "admin_area"

  def show
    @sections = IntegrationHealth.sections
  end
end
