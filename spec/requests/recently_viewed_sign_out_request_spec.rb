# frozen_string_literal: true

require "rails_helper"

# The list of recently opened projects lives in the browser (the recently_viewed cookie), so ending a session empties
# it: the next person at a shared computer starts with their own list.
RSpec.describe "Recently opened projects and sign-out", type: :request,
  mutant_expression: "ApplicationHelper#sign_out" do
  include ContentSpecHelpers

  let(:member) { create(:user, :regular_user) }
  let!(:project) { create(:repository, title: "Laser Lamp") }

  def open_project
    get repository_path(project.user_username, project.slug)
    expect(response).to have_http_status(:ok)
    expect(cookies[:recently_viewed]).to be_present
  end

  def project_link
    repository_path(project.user_username, project.id)
  end

  it "empties the list on sign-out" do
    content_login!(member)
    open_project
    delete perform_logout_path
    expect(cookies[:recently_viewed]).to be_blank

    get root_path
    expect(response.body).not_to include(project_link)
  end

  it "ends the session and keeps the chosen language" do
    content_login!(member)
    get root_path(locale: "fr")
    delete perform_logout_path
    expect([session[:user_id], session[:locale].to_s]).to eq([nil, "fr"])
  end

  it "stores no language on sign-out when none was chosen" do
    content_login!(member)
    delete perform_logout_path
    expect(session.key?("locale")).to be(false)
  end

  it "empties the list when a session that ran out is ended" do
    content_login!(member)
    open_project
    travel 73.hours do
      get help_path
      expect(cookies[:recently_viewed]).to be_blank
    end
  end

  describe "signing in while a session is open" do
    before do
      content_login!(member)
      open_project
    end

    it "starts a new list for another member" do
      content_login!(create(:user, :regular_user))
      expect(cookies[:recently_viewed]).to be_blank

      get root_path
      expect(response.body).not_to include(project_link)
    end

    it "keeps the list of the same member" do
      content_login!(member)
      get root_path
      expect(response.body).to include(project_link)
    end

    it "keeps the list when the sign-in is refused" do
      other = create(:user, :regular_user)
      post login_authentication_path, params: { username_email: other.username, password: "not the password" }
      expect(cookies[:recently_viewed]).to be_present
    end
  end

  it "keeps what a guest opened when they sign in" do
    open_project
    content_login!(member)
    get root_path
    expect(response.body).to include(project_link)
  end
end
