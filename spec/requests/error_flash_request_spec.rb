# frozen_string_literal: true

require "rails_helper"

# An error flash set before a redirect is shown on the page the redirect lands
# on, through the shared layouts/flash partial, with the same danger styling,
# alert role and close button as an alert, and is not shown again afterwards.
RSpec.describe "Error flash messages", type: :request, mutant_expression: "ProficientProjectsController*" do
  include ContentSpecHelpers

  let(:not_found) { "That project submission was not found. It may have been removed." }

  def flash_banners
    Nokogiri::HTML(response.body).css("#flash .alert[role=alert]")
  end

  it "shows an error once, styled as a danger alert, on the page the redirect lands on" do
    content_sign_in_as(:admin)
    post approve_project_proficient_projects_path, params: { oi_id: 0, order_item: { admin_comments: "x" } }
    expect(response).to redirect_to(requests_proficient_projects_path)

    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(flash_banners.map { |banner| banner.text.strip }).to eq([not_found])
    expect(flash_banners.first[:class]).to include("alert-danger", "alert-dismissible")
    expect(flash_banners.first.at_css("button.btn-close")["aria-label"]).to eq("Close")

    get requests_proficient_projects_path
    expect(response.body).not_to include(not_found)
  end

  it "shows the error in French for a French request" do
    content_sign_in_as(:staff)
    post revoke_project_proficient_projects_path, params: { oi_id: 0, order_item: { admin_comments: "x" }, locale: "fr" }
    expect(response).to redirect_to(requests_proficient_projects_path)

    follow_redirect!
    expect(flash_banners.map { |banner| banner.text.strip })
      .to eq(["Cette soumission de projet est introuvable. Elle a peut-être été supprimée."])
  end
end
