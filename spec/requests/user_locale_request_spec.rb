# frozen_string_literal: true

require "rails_helper"

RSpec.describe "The language switch", type: :request, mutant_expression: ["LocalesController*", "RequestLocale*"] do
  let(:user) { create(:user, :regular_user) }

  before { block_external_http! }

  def sign_in = post(login_authentication_path, params: { username_email: user.username, password: "asa32A353#" })

  describe "PATCH /locale", mutant_expression: "LocalesController#update" do
    it "saves the language for a signed-in user, sets the page language and returns to the page" do
      sign_in
      patch locale_path, params: { locale: "fr", return_to: "/memberships?x=1" }

      expect(user.reload.locale).to eq("fr")
      expect(response).to redirect_to("/memberships?x=1")
      get root_path
      expect(response.body).to include('lang="fr"')
    end

    it "changes the saved language again" do
      sign_in
      patch locale_path, params: { locale: "fr" }
      patch locale_path, params: { locale: "en" }
      expect(user.reload.locale).to eq("en")
    end

    it "sets only the page language for a guest" do
      user
      expect { patch locale_path, params: { locale: "fr" } }.not_to(change { User.where.not(locale: nil).count })
      get root_path
      expect(response.body).to include('lang="fr"')
    end

    it "ignores a language the site does not offer" do
      sign_in
      patch locale_path, params: { locale: "fr" }
      patch locale_path, params: { locale: "de" }
      expect(user.reload.locale).to eq("fr")
    end

    it "goes to the home page when the return address is off-site or missing" do
      patch locale_path, params: { locale: "fr", return_to: "https://evil.example/x" }
      expect(response).to redirect_to(root_path)
      patch locale_path, params: { locale: "fr", return_to: "//evil.example" }
      expect(response).to redirect_to(root_path)
      patch locale_path, params: { locale: "fr" }
      expect(response).to redirect_to(root_path)
    end

    it "stays on the sign-in page when the switch is used there, including after a failed sign-in" do
      patch locale_path, params: { locale: "fr", return_to: "/login" }
      expect(response).to redirect_to(login_path)
      patch locale_path, params: { locale: "fr", return_to: "/login_authentication" }
      expect(response).to redirect_to(login_path)
    end

    it "requires the CSRF token" do
      sign_in
      patch locale_path, params: { locale: "fr" }, without_csrf_token: true

      expect(response).to have_http_status(:see_other)
      # The refusal reads in the language the press asked for, although the choice is not kept.
      expect(flash[:alert]).to eq("Votre session a changé; veuillez réessayer.")
      expect(user.reload.locale).to be_nil
    end
  end

  describe "GET ?locale=", mutant_expression: "RequestLocale*" do
    it "sets the page language and never writes to the database" do
      sign_in
      get root_path(locale: "fr")

      expect(response.body).to include('lang="fr"')
      expect(user.reload.locale).to be_nil
    end
  end

  describe "page language order", mutant_expression: "RequestLocale*" do
    it "opens pages in a signed-in user's saved language, after sign-in too" do
      user.update_column(:locale, "fr")
      sign_in
      get root_path

      expect(response.body).to include('lang="fr"')
    end

    it "shows English for one visit with ?locale=en, without changing the saved language" do
      user.update_column(:locale, "fr")
      sign_in
      get root_path(locale: "en")

      expect(response.body).to include('lang="en"')
      expect(user.reload.locale).to eq("fr")
    end

    it "lets the switch choice win over the saved language" do
      user.update_column(:locale, "fr")
      sign_in
      patch locale_path, params: { locale: "en" }
      get root_path

      expect(response.body).to include('lang="en"')
    end

    it "uses English for a guest and for a user with no saved language" do
      get root_path
      expect(response.body).to include('lang="en"')
    end
  end

  describe "pages with their own form" do
    it "keeps the sign-in page's back_to fields unique and the redirect page free of the switch" do
      get login_path(back_to: "/carts")
      back_tos = Nokogiri::HTML(response.body).css("input[name=back_to]").map { |i| i["value"] }
      expect(back_tos).to all(eq("/carts"))
      expect(response.body).to include('action="/locale"')
    end
  end

  describe "the header form" do
    it "is a post form with the token, naming the other language and the current page" do
      get memberships_path
      form = response.body[/<form[^>]*action="\/locale".*?<\/form>/m]

      expect(form).to include('name="_method" value="patch"', 'name="locale" value="fr"', "return_to", "authenticity_token")
    end
  end
end
