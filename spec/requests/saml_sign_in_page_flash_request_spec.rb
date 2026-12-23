# frozen_string_literal: true

require "rails_helper"

# A refused POST from the wiki's sign-in page sends a signed-in person back to it with a message saying why.
RSpec.describe "Messages on the wiki's sign-in page", type: :request do
  include SamlAuthnRequestHelper

  let(:password) { "asa32A353#" }
  let(:wiki_page) { "/saml/auth?#{{ SAMLRequest: authn_request }.to_query}" }

  def sign_in(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
  end

  # What the page's "Use this account" button sends, from that page.
  def use_this_account(**options)
    post wiki_page, params: { submit: "current_user" },
                    headers: { "Referer" => "http://www.example.com#{wiki_page}" }, **options
  end

  def preview_as_regular_user_in_french
    sign_in(create(:user, :admin))
    post role_preview_path, params: { role: "regular_user" }
    get root_path(locale: "fr")
  end

  def alerts = Nokogiri::HTML(response.body).css(".alert").map { |alert| alert.text.squish }

  def expect_message_once(text)
    expect([response.status, response.location]).to eq([303, "http://www.example.com#{wiki_page}"])

    follow_redirect!
    expect(alerts).to eq([text])
    expect_no_message_on_the_next_visit
  end

  def expect_no_message_on_the_next_visit
    get wiki_page
    expect(alerts).to eq([])
  end

  it "says that the form was stale" do
    sign_in(create(:user, :regular_user))
    use_this_account(without_csrf_token: true)

    expect_message_once("Your session changed; please try again.")
  end

  it "says in French that the form was stale on a French page" do
    sign_in(create(:user, :regular_user))
    get root_path(locale: "fr")
    use_this_account(without_csrf_token: true)

    expect_message_once("Votre session a changé; veuillez réessayer.")
  end

  it "says why nothing is sent to the wiki while another role is previewed, in the page's language" do
    preview_as_regular_user_in_french
    use_this_account

    expect_message_once("Vous consultez le site en tant qu'utilisateur régulier. Quittez l'aperçu pour faire " \
                        "des modifications.")
    expect(response.body).not_to include("SAMLResponse")
  end
end
