# frozen_string_literal: true

require "rails_helper"

# The exact answers of the sign-in endpoints: the JSON a client receives (only the three session fields and a token
# that works as a Bearer token), what a refused sign-in says and where its links point, and that a refusal's message
# is shown once and does not come back on the next page.
RSpec.describe "Sign-in answers", type: :request,
  mutant_expression: ["SessionsController#login_authentication", "SessionsController#check_signed_in",
                      "SessionsController#resend_email_confirmation"] do
  let(:password) { "asa32A353#" }
  let(:user) { create(:user, :regular_user) }
  let(:support_email) { "uottawa.makerepo@gmail.com" }

  before { block_external_http! }

  def sign_in_with(username_email, given_password = password, **opts)
    post login_authentication_path, params: { username_email: username_email, password: given_password }, **opts
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def alert_html
    page.at_css(".alert")&.inner_html.to_s
  end

  def expect_alert_not_repeated(text)
    expect(alert_html).to include(text)
    get login_path
    expect(response.body).not_to include(text)
  end

  describe "the JSON of a successful sign-in" do
    it "carries the session fields of the user, no other column, and a token that signs in as that user" do
      sign_in_with(user.username, as: :json)
      body = response.parsed_body

      expect(body.keys).to match_array(%w[user signed_in token])
      expect(body["user"]).to eq("id" => user.id, "username" => user.username, "role" => user.role)
      expect(body["token"]).to be_a(String)

      reset!
      get check_signed_in_path, headers: { "Authorization" => "Bearer #{body['token']}" }
      expect(response.parsed_body["user"]["id"]).to eq(user.id)
    end
  end

  describe "GET /check_signed_in" do
    it "answers a signed-in session with the session fields only and a token that signs in as that user" do
      sign_in_with(user.username)
      get check_signed_in_path
      body = response.parsed_body

      expect(body.keys).to match_array(%w[signed_in user token])
      expect(body["signed_in"]).to eq("true")
      expect(body["user"]).to eq("id" => user.id, "username" => user.username, "role" => user.role)
      expect(body["token"]).to be_a(String)

      reset!
      get check_signed_in_path, headers: { "Authorization" => "Bearer #{body['token']}" }
      expect(response.parsed_body["user"]).to eq(body["user"])
    end
  end

  describe "a sign-in with missing fields" do
    it "answers the generic refusal when both fields are missing, for a page and for JSON" do
      post login_authentication_path
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("Incorrect username, email or password.")

      post login_authentication_path, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body).to eq("error" => "Incorrect username, email or password.")
    end

    it "answers the generic refusal when only the password is missing" do
      post login_authentication_path, params: { username_email: user.username }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("Incorrect username, email or password.")
    end
  end

  describe "an account that is not confirmed" do
    let(:unconfirmed) { create(:user, :regular_user_not_confirmed) }

    it "says so with a working link to resend the confirmation to the typed address" do
      sign_in_with(unconfirmed.email)
      link = page.at_css(".alert a")

      expect(page.at_css(".alert").text).to include("Please confirm your account before logging in, " \
                                                       "you can resend the email here")
      expect(link.text).to eq("here")
      expect(link["class"]).to eq("text-primary")
      expect(link["href"]).to eq(resend_email_confirmation_path(email: unconfirmed.email))
    end

    it "does not show the message again on the next page" do
      sign_in_with(unconfirmed.email)
      expect_alert_not_repeated("Please confirm your account")
    end
  end

  describe "a locked account" do
    before { user.update_columns(locked: true, locked_until: 5.minutes.from_now, auth_attempts: 5) }

    it "tells a page the account is locked, with a mailto link to the support address" do
      sign_in_with(user.username)
      link = page.at_css(".alert a")

      expect(page.at_css(".alert").text).to include("Your account has been locked due to " \
                                                       "too many failed login attempts")
      expect(link.text).to eq("contact an administrator")
      expect(link["class"]).to eq("text-primary")
      expect(link["href"]).to eq("mailto:#{support_email}?subject=Account%20Locked")
    end

    it "names the support address in the JSON message" do
      sign_in_with(user.username, as: :json)
      expect(response.parsed_body["error"]).to include("contact an administrator at #{support_email} to unlock")
    end
  end

  describe "an account that was deactivated" do
    let(:deactivated) { create(:user, :regular_user, deactivated_at: Time.current) }

    it "does not show the message again on the next page" do
      sign_in_with(deactivated.username)
      expect_alert_not_repeated("This account has been deactivated")
    end
  end

  describe "a wrong password" do
    it "does not show the message again on the next page" do
      sign_in_with(user.username, "wrong")
      expect_alert_not_repeated("Incorrect username, email or password.")
    end
  end

  # The wiki's sign-in page is held to the same in saml_login_page_request_spec.rb.
  { "the sign-in page" => [:login_path, "#login"], "the sign-in popup" => [:root_path, "#loginModal"] }
    .each do |name, (path, form)|
    it "tells password managers and phones which field is which on #{name}" do
      get public_send(path)

      fields = %w[username_email password].map { |field| page.at_css("#{form} input[name=#{field}]")["autocomplete"] }
      expect(fields).to eq(%w[username current-password])
    end
  end

  describe "GET /resend_email_confirmation" do
    it "puts the address from the link in the form's email field" do
      get resend_email_confirmation_path(email: "someone.new@example.test")
      expect(page.at_css("input[type=email]")["value"]).to eq("someone.new@example.test")
    end

    it "leaves the field empty without an address" do
      get resend_email_confirmation_path
      expect(page.at_css("input[type=email]")["value"]).to be_nil
    end
  end
end
