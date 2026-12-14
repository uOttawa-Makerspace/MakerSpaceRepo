# frozen_string_literal: true

require "rails_helper"

# Role matrix sweep. For every routed controller action (except the explicit EXCLUDED list) the real
# before_action chain runs once per role, with the action body replaced by `head :ok` (see
# spec/support/route_sweep.rb), and the answer is compared with the declared one in
# spec/fixtures/role_matrix.yml.
#
# Roles: guest (signed out: `User.new` on the web, no token on the API), regular_user, volunteer (a
# member of the volunteer Program, as `User#volunteer?` means), staff, admin. A role-only volunteer
# (role "volunteer", no Program row) is not a column: no before_action reads the role string, only
# `volunteer?` (program) and `staff?`, so such a user answers as a regular user. Key requests also admit
# Teams-program members: a targeted example covers them.
#
# Answers: "allowed" (the chain let the request through and the stubbed body ran), "body_gated" (the
# same, for the routes in BODY_GATED, whose real gate is inside the action body and is NOT exercised
# here), "redirect_sign_in" (redirect to the login page), "redirect" (any other redirect),
# "unauthorized", "forbidden", "not_found" (a rendered 404), "record_not_found" (the chain raised
# RecordNotFound), "authorization_not_checked" (the authorization guard found no check: never accepted
# in the matrix), "not_reached:<answer>" (an admin was refused for want of setup, so the role gates
# were not reached; the answer seen is pinned after the colon) or "status_<n>".
#
# What this does NOT prove: the action bodies are stubbed, so an owner or record check inside a body
# (BODY_GATED lists the reviewed ones) reads as allowed for every signed-in role. Their behaviour is
# pinned by request specs, not here.
#
# The spec fails when a role's answer differs from the matrix, when a routed action has no row, and
# when a row names a route that no longer exists. A new route gets its row from the generator:
#
#   ROLE_MATRIX_WRITE=1 bundle exec rspec spec/controllers/role_matrix_spec.rb
#
# which rewrites spec/fixtures/role_matrix.yml from the CURRENT behaviour. Read the diff before
# committing it: the generator records what the app does, not what it should do.
module RoleMatrixSweep
  ROLES = %i[guest regular_user volunteer staff admin].freeze
  MATRIX_PATH = Rails.root.join("spec/fixtures/role_matrix.yml")
  WRITE = ENV["ROLE_MATRIX_WRITE"] == "1"
  READER = "Card reader / tap box endpoint (another team's software): not exercised"

  # Routes the sweep cannot or must not run. Each needs a reason; the spec fails if one stops being routed.
  PREVIEWS = "ViewComponent previews exist only in development and test (view_component/engine.rb:23)"
  SIGNED_LINK = "Authenticated by a signed or emailed token in the request, not by role"
  EXCLUDED = {
    "rfid#card_number" => READER,
    "view_components#index" => PREVIEWS,
    "view_components#previews" => PREVIEWS,
    "errors#show" => "Error pages: rendered for any status by the exceptions app, no role gate",
    "google_calendar#webhook" => "Webhook: authenticated by the Google channel token (google_calendar_controller:14)",
    "job_orders#user_magic_approval" => SIGNED_LINK,
    "job_orders#user_magic_approval_confirmation" => SIGNED_LINK,
    "job_orders#pay" => SIGNED_LINK,
    "users#confirm" => SIGNED_LINK,
    "users#apply_confirmation" => SIGNED_LINK,
    "users#unlock_account" => SIGNED_LINK,
    "users#apply_unlock" => SIGNED_LINK,
    "users#reset_password_form" => SIGNED_LINK,
    "users#reset_password_confirmation" => SIGNED_LINK
  }.freeze

  EXCLUDED_PREFIXES = {
    "action_mailbox/" => "Inbound-mail ingress: authenticated by the mail provider's signature, not by role",
    "rails/conductor/" => "Rails development tooling, not routed in production",
    "active_storage/" => "Framework controllers, authenticated by signed blob ids",
    "custom_webhooks" => "Webhook: authenticated by a request signature, not by role",
    "saml_idp" => "SAML identity provider: authenticated by a signed SAML request",
    "view_components_system_test" => "Test-only preview route"
  }.freeze

  # Routes where the chain refuses an admin because of a real gate, not missing setup. Their rows are
  # pinned like any other, with the reason written above the row in the YAML.
  SIGNED_IN_REFUSED = "sign-up is for guests: a signed-in user of any role is sent home (users_controller.rb:441)"
  ADMIN_REFUSED = { "users#new" => SIGNED_IN_REFUSED, "users#create" => SIGNED_IN_REFUSED }.freeze

  # Routes whose real gate is inside the action body (stubbed here): a role the chain lets through reads
  # "body_gated", not "allowed". Reviewed list with the gate; the spec fails if one is no longer routed.
  BODY_GATED = {
    "job_orders#show" => "job_orders_controller.rb:67 accessible_by?",
    "job_orders/files#show" => "job_orders/files_controller.rb:12 accessible_by?",
    "chat_messages#index" => "chat_messages_controller.rb:16 can_access_order?",
    "chat_messages#create" => "chat_messages_controller.rb:6 can_access_order?",
    "comments#destroy" => "comments_controller.rb:25 admin or comment owner",
    "sub_space_booking#delete_remaining_recurring" => "sub_space_booking_controller.rb:265 admin or booking owner",
    "api/v1/users#show" => "api/v1/users_controller.rb:32 staff or self",
    "users#show" => "users_controller.rb:391 profile visibility",
    "order_items#update" => "order_items_controller.rb:57 own cart only",
    "order_items#destroy" => "order_items_controller.rb:86 own cart only",
    "walk_in_safety_sheets#update" => "walk_in_safety_sheets_controller.rb:48 own sheets only",
    "volunteer_task_joins#remove" => "volunteer_task_joins_controller.rb:41 staff or self",
    "project_proposals#unjoin_project_proposal" => "project_proposals_controller.rb:262 admin or own join",
    "volunteers#transcript" => "volunteers_controller.rb:130 guest sent to login, :135 user_id honoured for staff only",
    "key_requests#show" => "key_requests_controller.rb:23 owner or admin",
    "admin/users/activations#destroy" => "admin/users/activations_controller.rb:14 deactivatable_by?",
    "announcements#dismiss" => "announcements_controller.rb:24 signed in",
    "api/v1/training_session_certifications#create" =>
      "api/v1/training_session_certifications_controller.rb:12 editable_by?",
    "comments#vote" => "comments_controller.rb:39 not on own comment",
    "help#send_email" => "help_controller.rb:57 signed in",
    "key_certifications#show" => "key_certifications_controller.rb:7 owner or admin",
    "key_certifications#update" => "key_certifications_controller.rb:14 owner",
    "key_certifications#destroy_pdf" => "key_certifications_controller.rb:32 owner",
    "kiosk#show" => "kiosk_controller.rb:14 can_work_in?",
    "kiosk#sign_email" => "kiosk_controller.rb:32 can_work_in?",
    "locker_rentals#toggle_contacted" => "locker_rentals_controller.rb:140 staff",
    "printer_issues#destroy" => "printer_issues_controller.rb:93 admin",
    "project_proposals#create_revision" => "project_proposals_controller.rb:155 owner or admin",
    "repositories#add_like" => "repositories_controller.rb:185 editable_by?",
    "staff/training_sessions#update" => "staff/training_sessions_controller.rb:74 only admin changes the instructor",
    "staff_spaces#bulk_add_users" => "staff_spaces_controller.rb:3 admin",
    "sub_space_booking#update" => "sub_space_booking_controller.rb:169 approved edits are admin only",
    "badges#show" => "badges_controller.rb:36 deleted earner visible to admin only",
    "volunteer_hours#destroy" => "volunteer_hours_controller.rb:45 processed hours are staff only",
    "orders/cancellations#create" => "orders/cancellations_controller.rb:11 cancellable_by? (admin)"
  }.freeze

  # Every other route that does not answer "allowed" for an admin was stopped by missing setup (no record
  # for the stand-in id, a required param, a default space): its role gates were not reached, so each
  # cell reads "not_reached:<what it saw>". Ratchet: lower it as routes get setup.
  UNREACHED_LIMIT = 69
  NOT_REACHED = "not_reached"
  # Never wrapped in not_reached: a missing authorization check must always show.
  KEPT_ANSWERS = %w[allowed authorization_not_checked].freeze
  # Answers that come from the sign-in gate, which runs before any lookup.
  GUEST_GATE_ANSWERS = %w[redirect_sign_in unauthorized].freeze

  # What the matrix declares for `answers` (role => actual answer).
  def self.declared(route_key, answers)
    answers = mark_unreached(route_key, answers)
    return answers unless BODY_GATED.key?(route_key)

    answers.transform_values { |answer| answer == "allowed" ? "body_gated" : answer }
  end

  def self.mark_unreached(route_key, answers)
    return answers if %w[allowed authorization_not_checked].include?(answers["admin"]) || ADMIN_REFUSED.key?(route_key)

    answers.to_h do |role, answer|
      keep = KEPT_ANSWERS.include?(answer) || (role == "guest" && GUEST_GATE_ANSWERS.include?(answer))
      [role, keep ? answer : "#{NOT_REACHED}:#{answer}"]
    end
  end

  def self.excluded?(route)
    EXCLUDED.key?(route.key) || route.controller.start_with?(*EXCLUDED_PREFIXES.keys)
  end

  ALL_ROUTES = RouteSweep.routes
  SWEPT = ALL_ROUTES.reject { |r| excluded?(r) }
end

RSpec.describe "Role matrix", type: :controller do
  include RouteSweep

  sweep = RoleMatrixSweep
  roles = sweep::ROLES
  swept = sweep::SWEPT

  def matrix = @matrix ||= YAML.safe_load_file(RoleMatrixSweep::MATRIX_PATH)

  # Every role's answer for `route`, run in a savepoint that is rolled back, so the stand-in record
  # (id 1) and the users never outlive the route.
  def outcomes_for(route)
    answers = nil
    ActiveRecord::Base.transaction(requires_new: true) do
      create_stand_in_record(route)
      answers = RoleMatrixSweep::ROLES.to_h do |role|
        [role.to_s, route_outcome(route, user_for(role))]
      end
      raise ActiveRecord::Rollback
    end
    answers
  end

  def user_for(role)
    case role
    when :guest then nil
    when :volunteer then create(:user, :volunteer_with_volunteer_program)
    else create(:user, role)
    end
  end

  # "body_gated" holds when the chain allowed; "not_reached:x" holds while an admin is still refused and
  # the role still sees x.
  def answer_matches?(expected, answer, admin_answer)
    return answer == "allowed" if expected == "body_gated"
    return answer == expected unless expected.start_with?("#{RoleMatrixSweep::NOT_REACHED}:")

    admin_answer != "allowed" && expected == "#{RoleMatrixSweep::NOT_REACHED}:#{answer}"
  end

  def matrix_row(route)
    answers = RoleMatrixSweep.declared(route.key, outcomes_for(route)).map { |role, answer| "#{role}: #{answer}" }
    note = RoleMatrixSweep::ADMIN_REFUSED[route.key]
    [("# #{route.key}: #{note}" if note), %("#{route.key}": { #{answers.join(', ')} })].compact.join("\n")
  end

  def write_matrix
    lines = RoleMatrixSweep::SWEPT.sort_by(&:key).map { |route| matrix_row(route) }
    header = "# Generated by spec/controllers/role_matrix_spec.rb (ROLE_MATRIX_WRITE=1). Review every diff."
    File.write(RoleMatrixSweep::MATRIX_PATH, "#{header}\n#{lines.join("\n")}\n")
  end

  if sweep::WRITE
    it("writes the role matrix") { write_matrix }
  else
    it "sweeps enough routes" do
      expect(swept.size).to be > 300
      expect(swept.map(&:controller)).to include("admin/users", "api/v1/users", "printers", "volunteers")
    end

    it "excludes only routes that are still routed" do
      all = sweep::ALL_ROUTES
      expect(sweep::EXCLUDED.keys - all.map(&:key)).to be_empty
      expect(sweep::BODY_GATED.keys - swept.map(&:key)).to be_empty
      gone = sweep::EXCLUDED_PREFIXES.keys.reject { |prefix| all.any? { |r| r.controller.start_with?(prefix) } }
      expect(gone).to be_empty
    end

    it "declares every swept route" do
      missing = swept.map(&:key) - matrix.keys
      expect(missing).to be_empty,
        "routes missing from the matrix (ROLE_MATRIX_WRITE=1 writes rows): #{missing.join(', ')}"
    end

    it "has no row for a route that is gone or excluded" do
      stale = matrix.keys - swept.map(&:key)
      expect(stale).to be_empty, "stale matrix rows: #{stale.join(', ')}"
    end

    it "declares an answer for every role in every row" do
      expect(matrix.reject { |_, row| row.keys.sort == roles.map(&:to_s).sort }.keys).to be_empty
    end

    it "does not add routes whose role gates setup hides" do
      unreached = matrix.select { |_, row| row["admin"].start_with?(sweep::NOT_REACHED) }.keys
      limit = sweep::UNREACHED_LIMIT
      expect(unreached.size).to be <= limit, "#{unreached.size} routes not reached (limit #{limit})"
    end

    it "never accepts a missing authorization check" do
      missing = matrix.select { |_, row| row.values.any? { |a| a.include?("authorization_not_checked") } }.keys
      expect(missing).to be_empty, "no authorization check on: #{missing.join(', ')}"
    end

    it "admits Teams-program members to the key request routes staff may use" do
      teams = swept.select { |r| r.controller == "key_requests" && matrix[r.key]["staff"] == "allowed" }
      expect(teams).not_to be_empty
      member = create(:user)
      Program.create!(user_id: member.id, program_type: Program::TEAMS)
      expect(teams.map { |r| route_outcome(r, member) }.uniq).to eq(["allowed"])
    end

    it "admits volunteer-program members to the volunteer area" do
      row = matrix["volunteer_tasks#index"]
      expect([row["volunteer"], row["regular_user"]]).to eq(%w[allowed redirect])
    end

    it "tells the roles apart (the sweep is not vacuous)" do
      admin_users = swept.find { |r| r.key == "admin/users#index" }
      expect(outcomes_for(admin_users)).to eq(
        "guest" => "redirect_sign_in", "regular_user" => "redirect", "volunteer" => "redirect",
        "staff" => "redirect", "admin" => "allowed"
      )
    end

    swept.each do |route|
      it "#{route.key} answers each role as declared" do
        expected = matrix[route.key]
        next skip("no matrix row") unless expected

        actual = outcomes_for(route)
        wrong = actual.reject { |role, answer| answer_matches?(expected[role], answer, actual["admin"]) }
        messages = wrong.map { |role, answer| "#{route.key} as #{role}: expected #{expected[role]}, got #{answer}" }
        expect(wrong).to be_empty, messages.join("; ")
      end
    end
  end
end
