# frozen_string_literal: true

require "rails_helper"

# Who is shown the admin Feature and Delete buttons on a repository page.
RSpec.describe "Admin buttons on the repository page", type: :request do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let(:member) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: owner, title: "Laser Lamp", users: [owner, member]) }

  def page_for(user)
    content_login!(user) if user
    get repository_path(owner.username, repo.slug)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def feature_form(doc) = doc.at_css("form[action*='pin_unpin_repository']")

  def delete_form(doc) = doc.at_css("form[action*='delete_repository']")

  {
    "a guest" => -> { nil },
    "a regular user" => -> { create(:user, :regular_user) },
    "the owner" => -> { owner },
    "a member" => -> { member },
    "a staff member" => -> { create(:user, :staff) }
  }.each do |who, build_user|
    it "shows neither admin button to #{who}" do
      doc = page_for(instance_exec(&build_user))
      expect(feature_form(doc)).to be_nil
      expect(delete_form(doc)).to be_nil
      expect(doc.css("button, input[type=submit]").map { |b| b.text.strip.presence || b["value"] })
        .not_to include("Feature", "Unfeature")
    end
  end

  describe "for an admin" do
    let(:admin) { create(:user, :admin) }

    it "shows Feature and Delete, both aimed at this repository" do
      doc = page_for(admin)
      expect(feature_form(doc).at_css("button").text.strip).to eq("Feature")
      expect(feature_form(doc)["action"]).to include("repository_id=#{repo.id}")
      expect(delete_form(doc).at_css("button").text.strip).to eq("Delete")
      expect(delete_form(doc)["action"]).to include("id=#{repo.id}")
    end

    it "offers Unfeature, and the trophy line shows, once the repository is featured" do
      repo.update!(featured: true)
      doc = page_for(admin)
      expect(feature_form(doc).at_css("button").text.strip).to eq("Unfeature")
      expect(response.body).to include("fa-trophy")
    end

    it "shows no trophy line while the repository is not featured" do
      page_for(admin)
      expect(response.body).not_to include("fa-trophy")
    end
  end
end
