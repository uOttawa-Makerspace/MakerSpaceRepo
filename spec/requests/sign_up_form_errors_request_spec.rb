# frozen_string_literal: true

require "rails_helper"

# The sign-up form (HTML) states the password rules before it is sent and, when a sign-up is refused, shows each
# message once beside its field, linked to the field for assistive technology. Whether an address already has an
# account is never told.
RSpec.describe "Sign-up form errors", type: :request, mutant_expression: ["UsersController#create"] do
  let(:nine_chars) { "Qz7#kP2v!" }
  let(:strong) { "Qz7#kP2v!m" }

  before { block_external_http! }

  def sign_up(locale: nil, **overrides)
    attrs = FactoryBot.attributes_for(:user, :regular_user, name: "Pat Member", password: strong).merge(overrides)
    attrs[:password_confirmation] = overrides.fetch(:password_confirmation, attrs[:password])
    post users_path(locale: locale), params: { user: attrs }
  end

  def page_html = Nokogiri::HTML(response.body)

  def field(id) = page_html.at_css("##{id}")

  # The messages shown beside a field: the .invalid-feedback its aria-describedby names.
  def described_errors(id)
    ids = field(id)["aria-describedby"].to_s.split
    ids.filter_map { |ref| page_html.at_css("##{ref}.invalid-feedback")&.text }
  end

  def feedback_texts(container_selector)
    page_html.css("#{container_selector} .invalid-feedback, #{container_selector} .text-danger").map(&:text)
  end

  describe "the empty form" do
    it "states the password rules under the password field and links them to it", :aggregate_failures do
      get new_user_path
      hint = page_html.at_css("#user_password_hint")
      expect(hint.text).to eq("Use 10 to 256 characters, with at least 5 different characters. Do not use a " \
                              "common password, your username, a word from your email address, or “makerepo”.")
      expect(field("user_password")["aria-describedby"]).to eq("user_password_hint")
      expect(field("user_password")["aria-invalid"]).to be_nil
    end

    it "states the password rules in French" do
      get new_user_path(locale: "fr")
      expect(page_html.at_css("#user_password_hint").text).to eq(
        "Utilisez de 10 à 256 caractères, dont au moins 5 différents. N'utilisez pas un mot de passe courant, " \
        "votre nom d'utilisateur, un mot de votre adresse courriel ni « makerepo »."
      )
    end
  end

  { en: "is too short", fr: "est trop court" }.each do |locale, message|
    context "with a 9-character password in #{locale}" do
      it "re-renders the form, creates nothing and marks the password field" do
        expect { sign_up(locale: locale, password: nine_chars) }.not_to change(User, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(field("user_password")["class"]).to include("is-invalid")
        expect(field("user_password").next_element.text).to eq(message)
      end

      it "links the message to the field after the rules", :aggregate_failures do
        sign_up(locale: locale, password: nine_chars)
        expect(field("user_password")["aria-invalid"]).to eq("true")
        expect(field("user_password")["aria-describedby"]).to eq("user_password_hint user_password_error")
        expect(described_errors("user_password")).to eq([message])
      end
    end
  end

  it "shows a taken username once, beside the username field" do
    create(:user, :regular_user, username: "takenname")
    sign_up(username: "takenname")
    expect(response).to have_http_status(:unprocessable_content)
    expect(feedback_texts("#user_username ~")).to eq(["This username is already in use."])
    expect(described_errors("user_username")).to eq(["This username is already in use."])
  end

  it "shows an unaccepted waiver once, beside the waiver box" do
    sign_up(read_and_accepted_waiver_form: "0")
    expect(response).to have_http_status(:unprocessable_content)
    expect(feedback_texts(".form-check:has(#user_read_and_accepted_waiver_form)"))
      .to eq(["You must accept the terms of the waiver."])
    expect(described_errors("user_read_and_accepted_waiver_form")).to eq(["You must accept the terms of the waiver."])
  end

  it "shows passwords that do not match beside the confirmation field" do
    sign_up(password_confirmation: "#{strong}x")
    expect(response).to have_http_status(:unprocessable_content)
    expect(described_errors("user_password_confirmation")).to eq(["Passwords do not match."])
  end

  it "shows a missing password as blank when the form is sent without a password field" do
    attrs = FactoryBot.attributes_for(:user, :regular_user, name: "Pat Member").except(:password)
    expect { post users_path, params: { user: attrs } }.not_to change(User, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(described_errors("user_password")).not_to be_empty
  end

  describe "an address that already has an account" do
    before { create(:user, :regular_user, email: "taken@example.com") }

    it "is answered as a sign-up when nothing else is wrong" do
      expect { sign_up(email: "taken@example.com") }.not_to change(User, :count)
      expect(response).to redirect_to(root_path)
    end

    it "is not told when another field is refused" do
      sign_up(email: "taken@example.com", password: nine_chars)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).not_to include("already in use")
      expect(field("user_email")["aria-invalid"]).to be_nil
      expect(field("user_password").next_element.text).to eq("is too short")
    end
  end
end
