# frozen_string_literal: true

require "rails_helper"

# What the sign-in page the wikis send people to draws for a person. What goes to and from the wikis
# is pinned in saml_idp_request_spec.rb.
RSpec.describe "SAML sign-in page", type: :request do
  include SamlAuthnRequestHelper

  let(:password) { "asa32A353#" }
  let!(:user) { create(:user, :regular_user, password: BCrypt::Password.create(password)) }

  def page_html = Nokogiri::HTML(response.body)

  def sign_in_with(typed_password, locale: :en)
    post "/saml/auth", params: { SAMLRequest: authn_request, submit: "sign_in", username: user.username,
                                 password: typed_password, locale: locale }
  end

  %i[en fr].each do |locale|
    other = locale == :en ? :fr : :en

    context "in #{locale}" do
      it "shows the language switch in the bar, with no menu button in front of it" do
        get "/saml/auth", params: { SAMLRequest: authn_request, locale: locale }

        expect(page_html.css(".navbar-toggler, .collapse")).to be_empty
        expect(page_html.at_css("nav form[action='/locale'] button").text.strip).to eq(I18n.t("name", locale: other))
      end

      it "gives the username and password boxes a label and an autocomplete value" do
        get "/saml/auth", params: { SAMLRequest: authn_request, locale: locale }

        boxes = { "username" => %w[username_or_email username], "password" => %w[password current-password] }
        boxes.each do |id, (key, autocomplete)|
          label = page_html.at_css("label.visually-hidden[for='#{id}']")
          expect(label&.text).to eq(I18n.t("saml.login.#{key}", locale: locale))
          expect(page_html.at_css("input##{id}")["autocomplete"]).to eq(autocomplete)
        end
      end

      it "keeps the username and empties the password box when the sign-in is refused" do
        sign_in_with("not-the-password", locale: locale)

        expect(page_html.at_css("input#username")["value"]).to eq(user.username)
        expect(page_html.at_css("input#password")["value"]).to be_nil
        expect(response.body).not_to include("not-the-password")
      end

      it "says in the page's language that there were too many tries" do
        allow(RateLimitCounter).to receive(:increment).and_return(SessionsController::SIGN_IN_RATE_LIMIT[:to] + 1)
        sign_in_with(password, locale: locale)

        expect(response).to have_http_status(:too_many_requests)
        message = I18n.t("saml.login.too_many_requests", locale: locale, raise: true)
        expect(page_html.at_css(".alert").text).to include(message)
        expect(page_html.at_css("input#password")["value"]).to be_nil
      end
    end
  end

  it "tells a signed-in person which account they are using" do
    post login_authentication_path, params: { username_email: user.username, password: password }
    get "/saml/auth", params: { SAMLRequest: authn_request }

    who = page_html.at_css(".help strong")
    expect(who.text.squish).to eq("#{user.name} (#{user.username})")
    expect(page_html.at_css(".help").children.first.text.squish).to eq("You are currently signed in as")
  end

  it "keeps the wiki's request in the language switch after a refused sign-in" do
    query = { "SAMLRequest" => authn_request, "RelayState" => "rs1" }
    post "/saml/auth?#{query.to_query}", params: { submit: "sign_in", username: user.username, password: "wrong" }

    return_to = URI(page_html.at_css("form[action='/locale'] input[name='return_to']")["value"])
    expect([return_to.path, Rack::Utils.parse_query(return_to.query)]).to eq(["/saml/auth", query])
  end

  it "has neither a menu button nor a language switch on the page that sends the person back to the wiki" do
    sign_in_with(password)

    expect(page_html.at_css("input#SAMLResponse")).to be_present
    expect(page_html.css(".navbar-toggler, .collapse, form[action='/locale']")).to be_empty
  end
end
