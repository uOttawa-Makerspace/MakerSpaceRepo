# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin error lookup", type: :request, mutant_expression: "Admin::RecordedErrorsController*" do
  include ContentSpecHelpers
  include ActiveSupport::Testing::TimeHelpers

  around { |example| travel_to(Time.zone.local(2026, 11, 10, 14, 30)) { example.run } }

  def recorded(reference:, at: 1.hour.ago, **attributes)
    RecordedError.create!(reference: reference, request_id: "#{reference}-7b64", error_class: "RuntimeError",
                          message: "boom #{reference}", source: "static_pages#home", http_method: "GET", path: "/",
                          handled: false, occurred_at: at, **attributes)
  end

  describe "access" do
    it "sends a guest to sign in" do
      get admin_recorded_errors_path
      expect(response).to redirect_to(login_path(back_to: admin_recorded_errors_path))
    end

    %i[regular staff].each do |role|
      it "sends #{role} to the home page without showing any error" do
        recorded(reference: "3f2a9c1e")
        content_sign_in_as(role)
        get admin_recorded_errors_path(reference: "3f2a9c1e")
        expect(response).to redirect_to("/")
        follow_redirect!
        expect(response.body).not_to include("boom 3f2a9c1e")
      end
    end
  end

  describe "for an admin" do
    before { content_sign_in_as(:admin) }

    it "finds the errors of a reference, with time, class, message, request, user and handled" do
      user = create(:user, :regular_user, username: "lookupuser")
      recorded(reference: "3f2a9c1e", user: user, handled: true, http_method: "POST", path: "/things",
               source: "things#create", error_class: "ActiveRecord::StatementInvalid")
      recorded(reference: "aaaaaaaa")

      get admin_recorded_errors_path(reference: " 3f2a9c1e ")

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Errors with reference 3f2a9c1e", "boom 3f2a9c1e", "ActiveRecord::StatementInvalid",
                                       "POST /things", "things#create", "Yes (the user saw a message)",
                                       admin_user_path(user), "lookupuser", "13:30")
      expect(response.body).not_to include("boom aaaaaaaa")
    end

    it "says so when no error has the reference" do
      recorded(reference: "aaaaaaaa")
      get admin_recorded_errors_path(reference: "nothing1")
      expect(response.body).to include("No error was recorded with this reference in the last 30 days.")
      expect(response.body).not_to include("boom aaaaaaaa")
    end

    it "lists the latest 50, newest first, without a reference" do
      recorded(reference: "oldest00", at: 2.days.ago)
      50.times { |i| recorded(reference: format("new%05d", i), at: 1.hour.ago + i.seconds) }
      get admin_recorded_errors_path
      expect(response.body).to include("Latest 50 errors", "boom new00049", "Not signed in",
        "No (the user saw the error page)")
      expect(response.body).not_to include("boom oldest00")
      expect(response.body.index("boom new00049")).to be < response.body.index("boom new00000")
    end

    it "says so when nothing has been recorded" do
      get admin_recorded_errors_path
      expect(response.body).to include("No error has been recorded in the last 30 days.")
    end

    it "marks a deleted account" do
      user = create(:user, :regular_user, username: "goneuser")
      recorded(reference: "3f2a9c1e", user: user)
      user.soft_delete!
      get admin_recorded_errors_path(reference: "3f2a9c1e")
      expect(response.body).to include("goneuser", I18n.t("admin_area.users.deleted_badge"))
    end

    it "shows the page in French" do
      get admin_recorded_errors_path(locale: "fr")
      expect(response.body).to include("Recherche d&#39;erreurs")
    end

    it "is linked from the admin home and the admin menu" do
      get admin_index_path
      expect(response.body).to include(admin_recorded_errors_path, "Error Lookup", "Error lookup")
    end
  end
end
