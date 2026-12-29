# frozen_string_literal: true

require "rails_helper"

# Who the StaffOnly and AdminOnly gates let through and who they turn away, for each kind of
# user, through the staff dashboard (staff gate) and the admin area (admin gate). The refusal
# answers (page, JSON) of every other gated route are in admin_and_staff_gates_request_spec.rb.
RSpec.describe "Staff and admin gates", type: :request do
  traits = { regular: :regular_user, volunteer: :volunteer_with_volunteer_program, staff: :staff, admin: :admin }

  # Staff and admins work in a space; without one the staff dashboard answers before the gate's
  # recorded check is ever verified.
  def sign_in_trait(trait)
    attrs = %i[staff admin].include?(trait) ? { space: create(:space) } : {}
    log_in!(create(:user, trait, **attrs))
  end

  describe "the staff gate", mutant_expression: "StaffOnly#ensure_staff" do
    let(:path) { "/staff_dashboard" }

    it "sends a guest to sign in and back to the page afterwards" do
      get path
      expect(response).to redirect_to(login_path(back_to: path))
    end

    it "sends a guest to sign in for a JSON request too" do
      get path, headers: { "Accept" => "application/json" }
      expect(response).to redirect_to(login_path(back_to: path))
    end

    %i[regular volunteer].each do |role|
      it "turns a #{role} user home with the no-access message" do
        sign_in_trait(traits.fetch(role))
        get path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end

      it "answers a #{role} user's JSON request with 403" do
        sign_in_trait(traits.fetch(role))
        get path, headers: { "Accept" => "application/json" }
        expect(response).to have_http_status(:forbidden)
        expect(response.body).to be_empty
      end
    end

    %i[staff admin].each do |role|
      it "lets a #{role} user in" do
        sign_in_trait(traits.fetch(role))
        get path
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe "the admin gate", mutant_expression: "AdminOnly#ensure_admin" do
    let(:path) { "/admin" }

    it "sends a guest to sign in and back to the page afterwards" do
      get path
      expect(response).to redirect_to(login_path(back_to: path))
    end

    it "answers a guest's JSON request with 401 and the sign-in message" do
      get path, headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body).to eq("error" => "Please sign in.")
    end

    %i[regular volunteer staff].each do |role|
      it "turns a #{role} user home with the no-access message" do
        sign_in_trait(traits.fetch(role))
        get path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end

      it "answers a #{role} user's JSON request with 403" do
        sign_in_trait(traits.fetch(role))
        get path, headers: { "Accept" => "application/json" }
        expect(response).to have_http_status(:forbidden)
        expect(response.body).to be_empty
      end
    end

    it "lets an admin in" do
      sign_in_trait(traits.fetch(:admin))
      get path
      expect(response).to have_http_status(:ok)
    end
  end
end
