# frozen_string_literal: true

require "rails_helper"

# What a signed-in user who is refused by an admin-only or a staff-only gate gets back, for a page
# (HTML) and for a JSON request. Who each gate admits is pinned by the role matrix
# (spec/fixtures/role_matrix.yml); this file pins the refusal itself.
#
# Each row: the gate, the refused role (staff for admin-only gates, a regular user for staff-only
# gates, a volunteer where the volunteer area refuses everyone else first), the request, and the
# answer. An answer is { redirect: path, alert: text } or { status: symbol }.
RSpec.describe "Admin and staff gates: the refused answer", type: :request do
  root = "/"
  no_access = "You cannot access this area."
  # The one refusal of the AdminOnly and StaffOnly gates.
  refused_page = { redirect: root, alert: "You don't have access to that page." }
  refused_json = { status: :forbidden }

  gates = [
    # Admin-only gates
    { gate: "admin area (AdminOnly)", role: :staff, request: [:get, "/admin"],
      html: refused_page, json: refused_json },
    { gate: "faqs (AdminOnly)", role: :staff, request: [:get, "/faq/new"],
      html: refused_page, json: refused_json },
    { gate: "exams#destroy", role: :staff, request: [:delete, "/exams/0"],
      html: refused_page, json: refused_json },
    { gate: "proficient_projects#new", role: :staff, request: [:get, "/proficient_projects/new"],
      html: refused_page, json: refused_json },
    { gate: "project_requirements#create", role: :staff, request: [:post, "/project_requirements"],
      html: refused_page, json: refused_json },
    { gate: "project_kits#new", role: :staff, request: [:get, "/project_kits/new"],
      html: refused_page, json: refused_json },
    { gate: "learning_area#new", role: :staff, request: [:get, "/learning_area/new"],
      html: refused_page, json: refused_json },
    { gate: "printers#index", role: :staff, request: [:get, "/printers"],
      html: refused_page, json: refused_json },
    { gate: "printer_types#index", role: :staff, request: [:get, "/printer_types"],
      html: refused_page, json: refused_json },
    { gate: "printer_issues#update_notification_email", role: :staff,
      request: [:patch, "/printer_issues/update_notification_email"],
      html: refused_page, json: refused_json },
    { gate: "coupon_codes#index", role: :staff, request: [:get, "/coupon_codes"],
      html: refused_page, json: refused_json },
    { gate: "videos#index", role: :staff, request: [:get, "/videos"],
      html: refused_page, json: refused_json },
    { gate: "project_proposals#approve", role: :staff, request: [:post, "/project_proposals/approve"],
      html: refused_page, json: refused_json },
    { gate: "project_proposals#destroy", role: :staff, request: [:delete, :project_proposal],
      html: refused_page, json: refused_json },
    { gate: "order_items#revoke", role: :staff, request: [:post, "/order_items/0/revoke"],
      html: refused_page, json: refused_json },
    { gate: "sub_space_booking#publish", role: :staff, request: [:put, "/sub_space_booking/0/publish"],
      html: refused_page, json: refused_json },
    { gate: "memberships#admin_create_membership", role: :staff,
      request: [:post, "/memberships/admin_create_membership"],
      html: refused_page, json: refused_json },
    { gate: "staff_spaces#bulk_add_users", role: :staff, request: [:post, "/staff_spaces/bulk_add_users"],
      html: refused_page, json: refused_json },

    # Staff-only gates
    { gate: "staff area (StaffAreaController)", role: :regular, request: [:get, "/staff_dashboard"],
      html: refused_page, json: refused_json },
    { gate: "staff area: tap box console", role: :regular, request: [:get, "/staff/tap_box_console"],
      html: refused_page, json: refused_json },
    { gate: "users#flag", role: :regular, request: [:post, "/flag"],
      html: { redirect: root, alert: no_access }, json: { status: :forbidden } },
    { gate: "volunteer_task_requests#update_approval", role: :regular,
      request: [:put, "/volunteer_task_requests/update_approval"],
      html: { redirect: root, alert: no_access }, json: { redirect: root } },
    { gate: "locker_payments#update", role: :regular, request: [:patch, "/locker_rentals/0/locker_payments/0"],
      html: { status: :forbidden }, json: { status: :forbidden } },
    { gate: "order_items#order_item_modal", role: :regular, request: [:get, "/order_items/0/order_item_modal"],
      html: { status: :forbidden }, json: { status: :forbidden } },
    { gate: "proficient_projects#requests", role: :regular, request: [:get, "/proficient_projects/requests"],
      html: { redirect: "/development_programs", alert: "Only staff members can access this area." },
      json: { redirect: "/development_programs" } },
    { gate: "job_orders#admin", role: :regular, request: [:get, "/job_orders/admin"],
      html: { redirect: root, alert: no_access }, json: { redirect: root } },
    { gate: "kiosk#index", role: :regular, request: [:get, "/kiosk"],
      html: { redirect: root, alert: no_access }, json: { redirect: root } },
    { gate: "volunteers#emails", role: :volunteer, request: [:get, "/volunteers/emails"],
      html: { redirect: root, alert: no_access }, json: { redirect: root } },
    { gate: "volunteer_tasks#new (VolunteerAreaAccess#staff_access)", role: :volunteer,
      request: [:get, "/volunteer_tasks/new"],
      html: { redirect: root, alert: no_access }, json: { redirect: root } },
    { gate: "volunteer_hours#volunteer_hour_requests", role: :volunteer,
      request: [:get, "/volunteer_hours/volunteer_hour_requests"],
      html: { redirect: "/volunteer_hours", alert: "You are not authorized access this area" },
      json: { redirect: "/volunteer_hours" } },
    { gate: "sub_space_booking#users", role: :regular, request: [:get, "/sub_space_booking/users"],
      html: { redirect: root, alert: "You must be an admin or staff to view this page." }, json: { redirect: root } },

    # Staff or Teams-program gates
    { gate: "key_requests#index", role: :regular, request: [:get, "/key_requests"],
      html: { redirect: root, alert: no_access }, json: { redirect: root } },
    { gate: "key_certifications#show", role: :regular, request: [:get, "/key_certifications/0"],
      html: { redirect: root, alert: no_access }, json: { redirect: root } }
  ]

  traits = { staff: :staff, regular: :regular_user, volunteer: :volunteer_with_volunteer_program }

  def path_for(target)
    return target if target.is_a?(String)

    "/project_proposals/#{create(target).id}"
  end

  def expect_answer(answer, html:)
    if answer[:status]
      expect(response).to have_http_status(answer[:status])
      return
    end

    expect(response).to have_http_status(:found)
    expect(URI(response.location).path).to eq(answer[:redirect])
    expect(flash[:alert]).to eq(answer[:alert]) if html
  end

  gates.each do |row|
    context row[:gate] do
      before { log_in!(create(:user, traits.fetch(row[:role]))) }

      it "answers a page request from a #{row[:role]} user with #{row[:html]}" do
        verb, target = row[:request]
        public_send(verb, path_for(target))
        expect_answer(row[:html], html: true)
      end

      it "answers a JSON request from a #{row[:role]} user with #{row[:json]}" do
        verb, target = row[:request]
        public_send(verb, path_for(target), headers: { "Accept" => "application/json" })
        expect_answer(row[:json], html: false)
      end
    end
  end

  # A guest is sent to sign in by the gate itself where no sign-in check runs before it.
  context "with a guest at a staff gate the volunteer area checks first (volunteer_tasks#new)" do
    it "sends a page request to sign in" do
      get "/volunteer_tasks/new"
      expect(response).to have_http_status(:found)
      expect(URI(response.location).path).to eq("/login")
    end

    it "answers a JSON request with 401" do
      get "/volunteer_tasks/new", headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  it "answers a page's own background request (XMLHttpRequest) refused by a gate with 403" do
    log_in!(create(:user, :staff))
    get "/admin", xhr: true
    expect(response).to have_http_status(:forbidden)
  end
end
