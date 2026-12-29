# frozen_string_literal: true

require "rails_helper"

# An admin previews the site as staff or as a regular user (POST/DELETE /role_preview). The role lives in
# the cookie session only; the site is read-only meanwhile, except exiting the preview and signing out.
RSpec.describe "Role preview", type: :request do
  let(:password) { "asa32A353#" }
  let!(:space) { create(:space) }
  let(:admin) { create(:user, :admin) }
  let(:no_access) { "You don't have access to that page." }
  let(:read_only) { "You are viewing as a regular user. Exit the preview to make changes." }
  let(:french_read_only) do
    "Vous consultez le site en tant qu'utilisateur régulier. Quittez l'aperçu pour faire des modifications."
  end
  let(:upload_payload) do
    { blob: { filename: "x.bin", content_type: "application/octet-stream", byte_size: 4,
              checksum: OpenSSL::Digest::MD5.base64digest("abcd") } }
  end

  def log_in(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
    expect(response).to redirect_to(root_path)
  end

  def preview_as(role)
    post role_preview_path, params: { role: role }
  end

  def page_html
    Nokogiri::HTML(response.body)
  end

  describe "starting a preview" do
    it "sends a guest to sign in" do
      preview_as("staff")

      expect(URI.parse(response.location).path).to eq(login_path)
    end

    it "refuses a regular user" do
      log_in(create(:user, :regular_user))
      preview_as("staff")

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(no_access)
    end

    it "refuses a staff member, whatever role is asked for" do
      staff = create(:user, :staff)
      log_in(staff)

      %w[admin regular_user].each do |role|
        preview_as(role)
        expect(flash[:alert]).to eq(no_access)
      end
      get admin_users_path
      expect(response).to redirect_to(root_path)
      expect(staff.reload.role).to eq("staff")
    end

    it "refuses an admin asking for a role that cannot be previewed, and previews nothing" do
      log_in(admin)

      %w[admin volunteer].push("").each do |role|
        preview_as(role)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("That role cannot be previewed.")
      end
      get admin_users_path
      expect(response).to have_http_status(:ok)
    end

    it "refuses an admin signed in with a Bearer token only (the staff app), and keeps no preview" do
      post role_preview_path, params: { role: "staff" }, headers: { "Authorization" => "Bearer #{admin.token}" }

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(no_access)
      expect(session[:previewed_role]).to be_nil
    end

    it "offers an admin the two previews in the user menu, and nobody else" do
      log_in(admin)
      get root_path
      buttons = page_html.css("form[action='#{role_preview_path}'] button").map(&:text)
      expect(buttons).to eq(["View as staff", "View as a regular user"])
      expect(page_html.css("a[href='#{admin_settings_path}']")).to be_present

      delete perform_logout_path
      log_in(create(:user, :staff))
      get root_path
      expect(page_html.css("form[action='#{role_preview_path}']")).to be_empty
    end
  end

  describe "an admin previewing as staff" do
    before do
      log_in(admin)
      preview_as("staff")
    end

    it "says so and shows the banner on every page" do
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to start_with("You are now viewing the site as staff.")

      get root_path
      expect(page_html.at_css("#role-preview-banner-title").text).to include("You are viewing the site as staff.")
      expect(page_html.css("form[action='#{role_preview_path}'] button").map(&:text)).to eq(["Exit preview"])
    end

    it "is refused admin pages and still gets staff pages" do
      get admin_users_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(no_access)

      get staff_dashboard_index_path(space_id: space.id)
      expect(response).to have_http_status(:ok)
      expect(page_html.at_css("#role-preview-banner-title")).to be_present
    end

    it "refuses a Turbo form submit that staff could otherwise make, and changes nothing" do
      member = create(:user, :regular_user)
      turbo = { "Accept" => "text/vnd.turbo-stream.html, text/html, application/xhtml+xml" }

      expect { post "/flag", params: { flagged_user: member.id, flag_message: "test" }, headers: turbo }
        .not_to(change { member.reload.attributes.slice("flagged", "flag_message") })

      expect(response).to have_http_status(:see_other)
      expect(flash[:alert]).to eq("You are viewing as staff. Exit the preview to make changes.")
    end

    it "hides the admin area link and keeps the staff area link" do
      get root_path

      expect(page_html.css("a[href='#{admin_settings_path}']")).to be_empty
      expect(page_html.css("a[href='#{staff_dashboard_index_path}']")).to be_present
    end
  end

  describe "an admin previewing as a regular user" do
    before do
      log_in(admin)
      preview_as("regular_user")
    end

    it "is refused staff pages" do
      get staff_dashboard_index_path(space_id: space.id)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(no_access)
    end

    it "refuses a form post with the message, back on the page it came from, and changes nothing" do
      contact = create(:contact_info)

      delete admin_contact_info_path(contact), headers: { "Referer" => "http://www.example.com/help" }

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to("/help")
      expect(flash[:alert]).to eq(read_only)
      expect(ContactInfo.exists?(contact.id)).to be(true)
    end

    it "refuses a JSON POST" do
      post role_preview_path(format: :json), params: { role: "staff" }

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to eq("error" => read_only)
    end

    it "lets the admin switch the language, which is saved on the account as usual" do
      patch locale_path, params: { locale: "fr", return_to: "/help" }

      expect(response).to redirect_to("/help")
      expect(admin.reload.locale).to eq("fr")
      get root_path
      expect(page_html.at_css("#role-preview-banner-title").text).to include("en tant qu'utilisateur régulier")
      expect(admin.reload.role).to eq("admin")
    end

    it "refuses a direct upload with 403 and the message, and makes no blob",
      mutant_expression: "DirectUploadAuthentication*" do
      expect { post rails_direct_uploads_path, params: upload_payload, as: :json }
        .not_to change(ActiveStorage::Blob, :count)
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to eq("error" => read_only)
    end

    it "words the upload refusal in the session's language",
      mutant_expression: "DirectUploadAuthentication*" do
      get root_path(locale: "fr")

      post rails_direct_uploads_path, params: upload_payload, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to eq("error" => french_read_only)
    end

    it "words the upload refusal in the account's saved language when the session chose none",
      mutant_expression: "DirectUploadAuthentication*" do
      admin.update!(locale: "fr")

      post rails_direct_uploads_path, params: upload_payload, as: :json

      expect(response.parsed_body).to eq("error" => french_read_only)
    end

    it "does not refuse a Bearer upload that comes with a stale previewing cookie (the token never previews)",
      mutant_expression: "DirectUploadAuthentication*" do
      admin.bump_token_version!
      bearer = { "Authorization" => "Bearer #{admin.reload.token}" }

      expect { post rails_direct_uploads_path, params: upload_payload, as: :json, headers: bearer }
        .to change(ActiveStorage::Blob, :count).by(1)
    end

    it "stops previewing, uploads included, once the account is no longer an admin",
      mutant_expression: "DirectUploadAuthentication*" do
      admin.change_role!("staff")
      expect { post rails_direct_uploads_path, params: upload_payload, as: :json }
        .to change(ActiveStorage::Blob, :count).by(1)
      get root_path
      expect(page_html.at_css("#role-preview-banner-title")).to be_nil
    end

    it "answers a page's background request and a script request with 403 and the message" do
      post role_preview_path, params: { role: "staff" }, xhr: true, headers: { "Accept" => "text/html" }
      expect(response).to have_http_status(:forbidden)
      expect(response.body).to eq(read_only)

      post role_preview_path, params: { role: "staff" }, xhr: true, headers: { "Accept" => "text/javascript" }
      expect(response).to have_http_status(:forbidden)
      expect(response.media_type).to eq("text/plain")
      expect(response.body).to eq(read_only)
    end

    it "words the refusal in French on a French page" do
      get root_path(locale: "fr")
      post role_preview_path, params: { role: "staff" }

      expect(flash[:alert]).to eq(french_read_only)
    end

    it "can exit the preview, which restores the admin's own role" do
      delete role_preview_path

      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("You are viewing the site as yourself again.")
      get admin_users_path
      expect(response).to have_http_status(:ok)
      expect(page_html.at_css("#role-preview-banner-title")).to be_nil
      expect(admin.reload.role).to eq("admin")
    end

    it "can sign out, and signing in again previews nothing" do
      delete perform_logout_path
      expect(response).to redirect_to(root_path)
      get admin_users_path
      expect(URI.parse(response.location).path).to eq(login_path)

      log_in(admin)
      get admin_users_path
      expect(response).to have_http_status(:ok)
      expect(page_html.at_css("#role-preview-banner-title")).to be_nil
    end

    it "leaves the API's Bearer requests answering for the admin's own role" do
      token = ApiAccessToken.issue(admin).first

      get "/api/v1/training_session_options", params: { space_id: space.id },
                                              headers: { "Authorization" => "Bearer #{token}" }

      expect(response).to have_http_status(:ok)
      expect(admin.reload.role).to eq("admin")
    end
  end

  it "lets a signed-in user who previews nothing exit, which changes nothing" do
    log_in(create(:user, :regular_user))
    delete role_preview_path

    expect(response).to redirect_to(root_path)
    expect(flash[:notice]).to eq("You are viewing the site as yourself again.")
  end

  it "sends a guest exiting to sign in" do
    delete role_preview_path

    expect(URI.parse(response.location).path).to eq(login_path)
  end
end
