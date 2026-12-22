# frozen_string_literal: true

# Shared machinery for the route sweeps (authorization_coverage_spec, role_matrix_spec). A sweep
# builds a controller instance for a routed action, stubs who is signed in, replaces the action
# body with `head :ok` and runs the real before_action chain through `controller.process`.
# No request is made, so no action body (mail, HTTP, writes) ever runs.
module RouteSweep
  Route = Struct.new(:klass, :controller, :action, :parts) do
    def key = "#{controller}##{action}"
  end

  # Every routed controller action, one entry per controller#action (verbs and paths collapse).
  def self.routes
    Rails.application.routes.routes.filter_map do |route|
      controller = route.defaults[:controller]
      action = route.defaults[:action]
      next unless controller && action

      klass = "#{controller.camelize}Controller".safe_constantize
      Route.new(klass, controller, action, route.required_parts) if klass
    end.uniq(&:key)
  end

  # Runs the filter chain of `route` with `user` signed in (nil for a guest) and returns the
  # controller. `user` is what the cookie session and the API token resolve to.
  def run_route_filters(route, user, stub_templates: false)
    controller = route.klass.new
    controller.set_request!(sweep_request(route))
    controller.set_response!(route.klass.make_response!(controller.request))
    stub_signed_in(controller, user)
    stub_route_body(controller, route.action, stub_templates)
    controller.process(route.action)
    controller
  end

  def sweep_request(route)
    ActionController::TestRequest.create(route.klass).tap do |request|
      ids = route.parts.index_with { "1" }
      request.path_parameters = ids.merge(controller: route.controller, action: route.action)
    end
  end

  # Controllers whose id parameter should point at a real record (id 1), so the chain gets past the
  # record lookup to the role gates behind it. Only factories that build a valid record alone belong here.
  STAND_IN_FACTORIES = {
    "job_orders" => :job_order, "project_proposals" => :project_proposal,
    "admin/keys" => :key, "admin/key_transactions" => :key_transaction,
    "admin/users" => :user, "admin/users/activations" => :user, "sub_space_booking" => :sub_space_booking,
    "admin/trainings" => :training,
    "admin/training_sessions" => :training_session,
    "admin/certifications" => :certification, "admin/drop_off_locations" => :drop_off_location,
    "admin/job_options" => :job_option, "admin/job_service_groups" => :job_service_group,
    "admin/job_types" => :job_type, "admin/skills" => :skill, "admin/memberships" => :membership,
    "announcements" => :announcement, "videos" => :video, "repositories" => :repository, "comments" => :comment,
    "questions" => :question, "proficient_projects" => :proficient_project, "locker_rentals" => :locker_rental,
    "learning_area" => :learning_module, "staff/training_sessions" => :training_session,
    "volunteer_hours/corrections" => :volunteer_hour
  }.freeze

  # The records a stand-in cannot be valid without.
  # A comment's routes look up the repository by the same id (comments#create and #vote) or the comment
  # itself (comments#destroy), so both are id 1; a repository left to the sequence made the answer depend on
  # how fresh the test database was.
  STAND_IN_PARENTS = {
    comment: -> { { repository: create(:repository, id: 1) } },
    key_transaction: -> { { user: create(:user), key: create(:key, space: create(:space)) } },
    key: -> { { space: create(:space) } },
    volunteer_hour: -> { { approval: true } }
  }.freeze

  # Call it once per route, before running the roles.
  def create_stand_in_record(route)
    factory = STAND_IN_FACTORIES[route.controller]
    return unless factory

    parents = STAND_IN_PARENTS[factory]
    create(factory, id: 1, **(parents ? instance_exec(&parents) : {}))
  end

  # What the filter chain answered: "allowed" when the stubbed body ran, otherwise a short refusal
  # kind (see spec/controllers/role_matrix_spec.rb).
  def route_outcome(route, user)
    outcome_of(run_route_filters(route, user, stub_templates: true).response)
  rescue ActiveRecord::RecordNotFound
    "record_not_found"
  rescue Authorization::NotChecked
    "authorization_not_checked"
  end

  def outcome_of(response)
    case response.status
    when 200 then "allowed"
    when 301..308 then URI(response.location).path == "/login" ? "redirect_sign_in" : "redirect"
    when 401 then "unauthorized"
    when 403 then "forbidden"
    when 404 then "not_found"
    else "status_#{response.status}"
    end
  end

  # Web controllers resolve the user themselves (`current_user` memoises into @user, which filters
  # read), so only the cookie-session lookup is stubbed: nil leaves a blank `User.new`. The API
  # resolves its user from a bearer token, so there `current_user` is stubbed (nil: no token).
  def stub_signed_in(controller, user)
    controller.define_singleton_method(:session_user) { user }
    return unless controller.class.name.start_with?("Api::")

    controller.define_singleton_method(:current_user) { user }
  end

  # An action without a method renders its template implicitly; `stub_templates` stubs that render too.
  def stub_route_body(controller, action, stub_templates)
    controller.define_singleton_method(:default_render) { |*| head :ok } if stub_templates
    return unless controller.class.action_methods.include?(action)

    controller.define_singleton_method(action) { head :ok }
  end
end
