# frozen_string_literal: true

require "rails_helper"

# A project can stay listed after its owner's account is gone. Its cards say so and its page still opens.
RSpec.describe "A project whose owner is gone", type: :request, mutant_expression: "Repository#user_username" do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let!(:project) { create(:repository, owner: owner, title: "Orphan Lamp", users: [owner]) }

  before { owner.update_columns(deleted: true) }

  def card
    Nokogiri::HTML(response.body).css(".card").find { |node| node.text.include?("Orphan Lamp") }
  end

  def card_address
    card.at_css("a[href$='#{project.slug}']")["href"]
  end

  it "is listed on the home, explore and search pages as by a deleted user" do
    [root_path, explore_path, search_path(q: "Orphan")].each do |page|
      get page
      expect(response).to have_http_status(:ok), page
      expect(card.text).to include(I18n.t("users.repositories.by_deleted_user")), page
    end
  end

  it "says so in French on the home page" do
    get root_path(locale: "fr")
    expect(card.text).to include(I18n.t("users.repositories.by_deleted_user", locale: :fr))
  end

  it "opens from its card, for a guest" do
    get explore_path
    get card_address
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Orphan Lamp")
  end

  it "opens from its card, for an admin, who can reach its edit page" do
    content_sign_in_as(:admin)
    get explore_path
    get card_address
    expect(response).to have_http_status(:ok)

    get Nokogiri::HTML(response.body).at_css("a[href$='/edit']")["href"]
    expect(response).to have_http_status(:ok)
  end

  it "sends an old address with the former owner's name on to the project's page" do
    get repository_path(owner.username, project.slug)
    expect(response).to redirect_to(repository_path("deleted-user", project.slug))
  end

  it "leaves the address of a project with an owner under the owner's name" do
    owned = create(:repository, title: "Kept Lamp")
    get explore_path
    expect(response.body).to include(repository_path(owned.owner.username, owned.slug))
  end

  describe "handing it over", mutant_expression: "RepositoriesController#transfer_owner" do
    let(:member) { create(:user, :regular_user) }

    before { project.users << member }

    def hand_over_to(user)
      patch transfer_owner_repositories_path("deleted-user"),
            params: { repo_owner: { repository_id: project.id, owner_id: user.id } }
    end

    it "is refused to a member of the project, who is not its owner" do
      content_login!(member)
      hand_over_to(member)
      expect(flash[:alert]).to eq("You don't have the right permissions to perform this action")
      expect(project.reload.user_id).to eq(owner.id)
    end

    it "is left to an admin" do
      content_sign_in_as(:admin)
      hand_over_to(member)
      expect(flash[:notice]).to eq("Repository ownership was successfully transferred.")
      expect(project.reload.user_id).to eq(member.id)
    end
  end

  it "leaves the home page card of a project with an owner under the owner's name, in both languages" do
    owned = create(:repository, title: "Kept Lamp")
    { "en" => "by", "fr" => "par" }.each do |locale, by|
      get root_path(locale:)
      kept = Nokogiri::HTML(response.body).css(".card").find { |node| node.text.include?("Kept Lamp") }
      expect(kept.at_css(".card-text").text).to eq("#{by} #{owned.owner.username}")
    end
  end

  it "keeps an address no account can take" do
    expect(build(:user, username: "deleted-user")).not_to be_valid
  end
end
