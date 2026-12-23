# frozen_string_literal: true

require "rails_helper"

# The password-guess budget (10 per 3 minutes per IP) shared by
# SessionsController#login_authentication (HTML + JSON) and
# SamlIdpController#auth (submit=sign_in).
#
# Counts are the real RateLimitCounter (a database table): the limiter's key,
# scope, limit and window are the app's own.
RSpec.describe "Login rate limit (real counter)", type: :request,
  mutant_expression: ["SessionsController*", "SamlIdpController*"] do
  include ActiveSupport::Testing::TimeHelpers
  include SamlAuthnRequestHelper

  let(:password) { "asa32A353#" }
  let!(:user) { create(:user, :regular_user, password: BCrypt::Password.create(password)) }

  # Unknown usernames: every failure is the plain refusal and never locks an account.
  def failed_html_login(n = 0, ip: nil, as: nil)
    post login_authentication_path,
         params: { username_email: "nobody-#{n}", password: "wrong" },
         env: ip ? { "REMOTE_ADDR" => ip } : {},
         as: as
  end

  def failed_saml_login(n = 0, ip: nil, username: "nobody-#{n}", pw: "wrong")
    post "/saml/auth",
         params: { SAMLRequest: authn_request, RelayState: "rs1", submit: "sign_in", username: username, password: pw },
         env: ip ? { "REMOTE_ADDR" => ip } : {}
  end

  def expect_refused_normally
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).not_to include("Too many requests")
  end

  def expect_rate_limited_json
    expect(response).to have_http_status(:too_many_requests)
    expect(response.media_type).to eq("application/json")
    expect(response.body).to eq('{"error":"Too many requests"}')
  end

  def expect_rate_limited_page
    expect([response.status, response.media_type]).to eq([429, "text/html"])
    expect(sign_in_page_says).to eq(["Too many requests. Please wait a few minutes and try again.",
                                     login_authentication_path])
  end

  # The message of the sign-in page and where its form posts.
  def sign_in_page_says = [page.at_css(".alert").text.squish, page.at_css("#login form")["action"]]

  def page = Nokogiri::HTML(response.body)

  it "refuses 10 failed HTML logins normally, then answers the 11th with 429 (and not even the right password gets in)" do
    10.times do |i|
      failed_html_login(i)
      expect_refused_normally
    end
    failed_html_login(10)
    expect_rate_limited_page

    post login_authentication_path, params: { username_email: user.username, password: password }
    expect(response).to have_http_status(:too_many_requests)
    expect(session[:user_id]).to be_nil
  end

  it "limits the JSON login with the same 10-then-429 budget" do
    10.times do |i|
      failed_html_login(i, as: :json)
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)["error"]).to eq("Incorrect username, email or password.")
    end
    failed_html_login(10, as: :json)
    expect_rate_limited_json
  end

  it "shares one budget between HTML, JSON and SAML sign-in: 3 HTML + 3 JSON + 4 SAML, then every surface is refused" do
    3.times { |i| failed_html_login(i) ; expect_refused_normally }
    3.times { |i| failed_html_login(i + 3, as: :json); expect(response).to have_http_status(:unprocessable_content) }
    4.times do |i|
      failed_saml_login(i)
      expect(response).to have_http_status(:ok)
    end

    failed_saml_login(99)
    expect(response).to have_http_status(:too_many_requests)
    expect(response.body).to include("Too many requests. Please wait a few minutes and try again.")

    failed_html_login(100)
    expect_rate_limited_page
  end

  it "counts SAML attempts against the HTML login budget: 6 SAML + 4 HTML, then the next HTML login is refused" do
    6.times { |i| failed_saml_login(i); expect(response).to have_http_status(:ok) }
    4.times { |i| failed_html_login(i); expect_refused_normally }
    failed_html_login(10)
    expect_rate_limited_page
  end

  it "counts HTML attempts against the SAML budget: 6 HTML + 4 SAML, then the next SAML sign-in is refused, valid password or not" do
    6.times { |i| failed_html_login(i); expect_refused_normally }
    4.times { |i| failed_saml_login(i); expect(response).to have_http_status(:ok) }
    failed_saml_login(0, username: user.username, pw: password)
    expect(response).to have_http_status(:too_many_requests)
    expect(response.body).not_to include("SAMLResponse")
  end

  it "does not touch another IP's budget" do
    10.times { |i| failed_html_login(i) }
    failed_html_login(10)
    expect(response).to have_http_status(:too_many_requests)

    failed_html_login(11, ip: "203.0.113.50")
    expect_refused_normally
    failed_saml_login(12, ip: "203.0.113.50")
    expect(response).to have_http_status(:ok)
    post login_authentication_path, params: { username_email: user.username, password: password }, env: { "REMOTE_ADDR" => "203.0.113.50" }
    expect(response).to redirect_to(root_path)
  end

  it "keeps refusing inside the 3-minute window and allows logins again once it has passed" do
    start = Time.zone.now
    travel_to(start) do
      10.times { |i| failed_html_login(i) }
      failed_html_login(10)
      expect(response).to have_http_status(:too_many_requests)
    end

    travel_to(start + 2.minutes + 30.seconds) do
      failed_html_login(11)
      expect(response).to have_http_status(:too_many_requests)
    end

    travel_to(start + 3.minutes + 1.second) do
      failed_html_login(12)
      expect_refused_normally
      post login_authentication_path, params: { username_email: user.username, password: password }
      expect(response).to redirect_to(root_path)
    end
  end

  it "shows a signed-in person the page under their own header at the limit, and leaves them signed in" do
    post login_authentication_path, params: { username_email: user.username, password: password }
    9.times { |i| failed_html_login(i) }

    failed_html_login(10)

    expect_rate_limited_page
    expect(page.at_css("nav.navbar").text).to include(user.username)
    get check_signed_in_path
    expect(response.parsed_body["user"]["id"]).to eq(user.id)
  end

  describe "the answer to one try too many" do
    before do
      allow(RateLimitCounter).to receive(:increment).and_return(SessionsController::SIGN_IN_RATE_LIMIT[:to] + 1)
    end

    def try_to_sign_in(name, locale: nil, **options)
      params = { username_email: name, password: "typed-secret-1", locale: locale }.compact
      post login_authentication_path, params: params, **options
    end

    # What the staff app, which asks for JSON, has always read; other requests Rails does not read as one for a page
    # get the same.
    {
      "a request that sends JSON and asks for JSON" => { as: :json },
      "an Accept of JSON" => { headers: { "Accept" => "application/json" } },
      "an Accept of anything" => { headers: { "Accept" => "*/*" } },
      "an Accept of XML" => { headers: { "Accept" => "application/xml" } }
    }.each do |asked_as, options|
      it "is the same JSON as before for #{asked_as}" do
        try_to_sign_in(user.username, **options)
        expect_rate_limited_json
      end
    end

    it "is the same JSON as before for the .json address" do
      post "#{login_authentication_path}.json", params: { username_email: user.username, password: password }
      expect_rate_limited_json
    end

    # Rails reads these two as requests for a page when they are not XHR, though neither is a browser's.
    {
      "no Accept" => nil,
      "axios's default Accept, without XHR" => "application/json, text/plain, */*"
    }.each do |asked_as, accept|
      it "is the sign-in page for a request with #{asked_as}" do
        try_to_sign_in(user.username, headers: { "Accept" => accept })

        expect(request.headers["Accept"]).to eq(accept)
        expect_rate_limited_page
      end
    end

    it "is the sign-in page for a form that Turbo sends" do
      turbo_accepts = "text/vnd.turbo-stream.html, text/html, application/xhtml+xml"
      try_to_sign_in(user.username, headers: { "Accept" => turbo_accepts })
      expect_rate_limited_page
    end

    it "keeps the typed username and the page to go back to, and not the password" do
      post login_authentication_path,
           params: { username_email: user.username, password: "typed-secret-1", back_to: "/hours" }

      expect(page.at_css("#login input#username_email")["value"]).to eq(user.username)
      expect(page.at_css("#login input#password")["value"]).to be_nil
      expect(page.at_css("#login input[name=back_to]")["value"]).to eq("/hours")
      expect(response.body).not_to include("typed-secret-1")
      expect(session[:user_id]).to be_nil
    end

    %w[en fr].each do |locale|
      it "is in the page's language (#{locale})" do
        try_to_sign_in(user.username, locale: locale)

        expect(response).to have_http_status(:too_many_requests)
        expect(page.at_css("html")["lang"]).to eq(locale)
        expect(page.at_css(".alert").text.squish)
          .to eq(I18n.t("saml.login.too_many_requests", locale: locale, raise: true))
      end
    end

    it "does not tell an account that exists from one that does not" do
      answers = [user.username, "nobody-here"].map do |name|
        try_to_sign_in(name)
        expect_rate_limited_page
        main = page.at_css("main")
        main.css("input[name=authenticity_token]").each(&:remove) # masked afresh on every page
        main.to_html.gsub(name, "NAME")
      end

      expect(answers.first).to eq(answers.last)
    end

    it "does not show the message again on the next page" do
      try_to_sign_in(user.username)
      get login_path

      expect(response.body).not_to include("Too many requests")
    end
  end

  it "does not count GET /login" do
    12.times { get login_path }
    expect(response).to have_http_status(:ok)
    failed_html_login(0)
    expect_refused_normally
  end
end
