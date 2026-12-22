# frozen_string_literal: true

require "rails_helper"

# How the shared controller answers what no action handled: a record that does not exist, a missing form field, a guest at
# a signed-in page, a refused request, a refused form (stale CSRF token) and the sign-in redirect that remembers the page.
RSpec.describe "Shared controller answers", type: :request,
  mutant_expression: ["ApplicationController*", "ApplicationController#stale_form",
                      "ApplicationController#stale_form_target", "ApplicationController#set_last_seen_at",
                      "ApplicationController#unsafe_redirect_path?"] do
  include ActiveSupport::Testing::TimeHelpers

  let(:password) { "asa32A353#" }
  let!(:space) { create(:space) }
  let(:staff) { create(:user, :staff, space: space, username: "staffmember") }
  let(:member) { create(:user, :regular_user, username: "plainmember") }
  let(:stale_form_message) { "Your session changed; please try again." }
  let(:not_found_text) { "That page or record could not be found. It may have been removed, or the link may be wrong." }

  def sign_in(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
    expect(response).to redirect_to(root_path)
  end

  def reference
    response.parsed_body["reference"]
  end

  describe "a record that does not exist" do
    before { sign_in(staff) }

    it "renders the not-found page with a 404 for a page" do
      get printer_issue_path(0)
      expect(response).to have_http_status(:not_found)
      expect(response.media_type).to eq("text/html")
      expect(response.body).to include("Page not found").and include(not_found_text)
      expect(response.body).to include('<main').or include("<h1")
    end

    it "words the page in French when the request asks for French" do
      get printer_issue_path(0, locale: "fr")
      expect(response).to have_http_status(:not_found)
      expect(response.body).to include("Cette page ou cet élément est introuvable.")
    end

    it "answers JSON with the message and a reference that is the start of the request id" do
      get printer_issue_path(0), headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body.keys).to match_array(%w[error reference])
      expect(response.parsed_body["error"]).to eq(not_found_text)
      expect(reference).to eq(response.headers["X-Request-Id"].first(8))
    end

    it "words the JSON in French when the request asks for French" do
      get printer_issue_path(0, locale: "fr"), headers: { "Accept" => "application/json" }
      expect(response.parsed_body["error"]).to eq("Cette page ou cet élément est introuvable. Il a peut-être été supprimé, ou le lien est erroné.")
    end

    it "answers any other format with an empty 404" do
      get printer_issue_path(0), headers: { "Accept" => "text/plain" }
      expect(response).to have_http_status(:not_found)
      expect(response.body).to be_empty
    end
  end

  describe "a form with a required field missing" do
    before { sign_in(staff) }

    it "sends a page home with a message naming the field" do
      post printer_issues_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("The form is missing required information (printer_issue). Reload the page and try again.")
    end

    it "words the message in French when the request asks for French" do
      post printer_issues_path(locale: "fr")
      expect(flash[:alert]).to eq("Il manque des informations obligatoires dans le formulaire (printer_issue). Rechargez la page et réessayez.")
    end

    it "answers JSON with 400, the message and a reference" do
      post printer_issues_path, headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body.keys).to match_array(%w[error reference])
      expect(response.parsed_body["error"]).to eq("The form is missing required information (printer_issue). Reload the page and try again.")
      expect(reference).to eq(response.headers["X-Request-Id"].first(8))
    end
  end

  describe "a guest at a page that needs sign-in" do
    it "sends a page to sign in, back to the page afterwards" do
      get settings_profile_path
      expect(response).to redirect_to(login_path(back_to: settings_profile_path))
    end

    it "sends a HEAD request to sign in, back to the page afterwards" do
      head settings_profile_path
      expect(response).to redirect_to(login_path(back_to: settings_profile_path))
    end

    it "answers a script request with the redirect script and 401" do
      get settings_profile_path, headers: { "Accept" => "text/javascript" }, xhr: true
      expect(response).to have_http_status(:unauthorized)
      expect(response.body).to eq("window.location.href = '/login'")
    end

    it "answers a JSON request with 401 and the sign-in message" do
      get settings_profile_path, headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body).to eq("error" => "Please sign in.")
    end

    it "sends a form post back to the page it came from" do
      post comments_create_path(0), headers: { "Referer" => "http://www.example.com/somewhere/else" }
      expect(response).to redirect_to(login_path(back_to: "/somewhere/else"))
    end

    it "sends a form post with no referer to plain sign-in" do
      post comments_create_path(0)
      expect(response).to redirect_to(login_path)
    end

    it "does not send a form post back to the sign-in page it came from" do
      post comments_create_path(0), headers: { "Referer" => "http://www.example.com/login" }
      expect(response).to redirect_to(login_path)
    end
  end

  describe "where a sign-in goes next" do
    it "does not go back to the sign-in page, however it is spelled" do
      post login_authentication_path,
           params: { username_email: member.username, password: password, back_to: "http://www.example.com/login" }
      expect(response).to redirect_to(root_path)
    end

    it "does not go to a path a browser would read as another host" do
      post login_authentication_path,
           params: { username_email: member.username, password: password, back_to: "/\\evil.example/path" }
      expect(response).to redirect_to(root_path)
    end
  end

  describe "a refused request" do
    before { sign_in(member) }

    it "answers a Turbo Stream request with 403" do
      get "/admin", headers: { "Accept" => "text/vnd.turbo-stream.html" }
      expect(response).to have_http_status(:forbidden)
      expect(response.body).to be_empty
    end

    it "answers a script request with 403" do
      get "/admin", headers: { "Accept" => "text/javascript" }
      expect(response).to have_http_status(:forbidden)
    end

    it "sends a page home with the no-access message in French when the request asks for French" do
      get "/admin", params: { locale: "fr" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Vous n'avez pas accès à cette page.")
    end
  end

  describe "a refused form" do
    before { sign_in(member) }

    def refused_post(headers = {})
      post perform_logout_path, headers: headers, without_csrf_token: true
    end

    it "is sent back to a page of this site named with https too" do
      refused_post("Referer" => "https://www.example.com/settings/profile?tab=2")
      expect(response).to have_http_status(:see_other)
      expect(response.headers["Location"]).to eq("http://www.example.com/settings/profile?tab=2")
    end

    it "is sent back to the referring page, query included" do
      refused_post("Referer" => "http://www.example.com/settings/profile?tab=2")
      expect(response.headers["Location"]).to eq("http://www.example.com/settings/profile?tab=2")
    end

    it "is answered as plain text for another format" do
      refused_post("ACCEPT" => "application/xml")
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.media_type).to eq("text/plain")
      expect(response.body).to eq(stale_form_message)
    end

    it "is answered with the message and 422 for a background request" do
      refused_post("X-Requested-With" => "XMLHttpRequest")
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to eq(stale_form_message)
    end

    it "is answered with JSON for a JSON request" do
      refused_post("ACCEPT" => "application/json")
      expect(response.media_type).to eq("application/json")
      expect(response.parsed_body).to eq("error" => stale_form_message)
    end
  end

  describe "a refused form from the sign-in page" do
    def refused_login(referer)
      post login_authentication_path, params: { username_email: member.username, password: password },
                                      headers: { "Referer" => referer }, without_csrf_token: true
    end

    it "goes back to the sign-in page without a back_to when the page had none" do
      refused_login("http://www.example.com/login")
      expect(response).to redirect_to(login_path)
      expect(response.headers["Location"]).to eq("http://www.example.com/login")
    end

    it "goes back to the sign-in page without a back_to when the page's was empty" do
      refused_login("http://www.example.com/login?back_to=")
      expect(response.headers["Location"]).to eq("http://www.example.com/login")
    end

    it "keeps the first back_to when the page had several" do
      refused_login("http://www.example.com/login?back_to=%2Ffirst&back_to=%2Fsecond")
      expect(response.headers["Location"]).to eq("http://www.example.com/login?back_to=%2Ffirst")
    end
  end

  describe "the cart a page is drawn with" do
    let!(:alpha) { create(:proficient_project, title: "Alphaprint", cc: 10) }
    let!(:beta) { create(:proficient_project, title: "Betaprint", cc: 10) }
    let(:buyer) { create(:user, :regular_user, username: "alphabuyer") }

    def add_to_cart(project)
      post order_items_path, params: { order_item: { proficient_project_id: project.id, quantity: 1 } }
    end

    def cart_page
      get carts_path
      expect(response).to have_http_status(:ok)
      response.body
    end

    it "is the cart the session points at, and the session keeps pointing at it" do
      sign_in(buyer)
      add_to_cart(alpha)
      order_id = session[:order_id]
      expect(order_id).to eq(buyer.orders.last.id)

      expect(cart_page).to include("Alphaprint")
      expect(session[:order_id]).to eq(order_id)
    end

    it "is the user's open cart when the session points at none" do
      Order.create!(user: member).order_items.create!(proficient_project: beta, quantity: 1)
      sign_in(member)
      expect(session[:order_id]).to be_nil
      expect(cart_page).to include("Betaprint")
    end

    it "is empty for a user with no open cart" do
      sign_in(member)
      expect(cart_page).not_to include("Alphaprint")
      expect(cart_page).not_to include("Betaprint")
    end

    it "is never another user's cart left in the session, which is forgotten" do
      sign_in(buyer)
      add_to_cart(alpha)
      Order.create!(user: member).order_items.create!(proficient_project: beta, quantity: 1)
      sign_in(member)
      expect(session[:order_id]).to eq(buyer.orders.last.id)

      body = cart_page
      expect(body).to include("Betaprint")
      expect(body).not_to include("Alphaprint")
      expect(session[:order_id]).to be_nil
    end

    it "is never a cart that was already checked out, which is forgotten" do
      sign_in(buyer)
      add_to_cart(alpha)
      buyer.orders.last.update_columns(status: "completed")

      expect(cart_page).not_to include("Alphaprint")
      expect(session[:order_id]).to be_nil
    end

    it "is never a cart that no longer exists, which is forgotten" do
      sign_in(buyer)
      add_to_cart(alpha)
      buyer.orders.last.order_items.destroy_all
      buyer.orders.last.destroy!

      expect(cart_page).not_to include("Alphaprint")
      expect(session[:order_id]).to be_nil
    end
  end

  describe "the signed-in user's saved language" do
    it "words the pages in it" do
      member.update!(locale: "fr")
      sign_in(member)
      get root_path
      expect(response.body).to include('lang="fr"')
    end
  end

  describe "last seen" do
    it "is kept in the session as well as on the account" do
      travel_to(Time.zone.local(2026, 3, 10, 12, 0, 0)) do
        sign_in(member)
        get settings_profile_path
        expect(member.reload.last_seen_at).to eq(Time.current)
        expect(Time.zone.parse(session[:last_seen_at].to_s)).to eq(Time.current)
      end
    end
  end
end
