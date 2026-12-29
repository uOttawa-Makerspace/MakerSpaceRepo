# frozen_string_literal: true

require "rails_helper"

# Projects are filed under categories and equipment. A project page links each of them to a page that lists every
# public project with the same one, and Explore and the liked projects can be narrowed to a category.
RSpec.describe "Projects by category and equipment", type: :request do
  let(:member) { create(:user, :regular_user) }

  def doc = Nokogiri::HTML(response.body)

  # The titles of the listed projects among +repos+, in the order of the page.
  def listed(*repos)
    text = doc.text
    repos.map(&:title).select { |title| text.include?(title) }.sort_by { |title| text.index(title) }
  end

  # Opens the page at +path+, follows its link with this text and expects a page that answers.
  def follow_link(path, text)
    get path
    get doc.css("a").find { |a| a.text.squish == text.squish }["href"]
    expect(response).to have_http_status(:ok)
  end

  def sign_in(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
  end

  describe "the category links of a project page" do
    ["Virtual Reality / Realité virtuelle", "Virtual Reality", "GNG2101/GNG2501", "Wearable"].each do |name|
      it "lead from #{name} to a list with the project" do
        repo = create(:repository, title: "Robot Arm")
        Category.create!(repository: repo, name: name)
        other = create(:repository, title: "Laser Lamp")

        follow_link(repository_path(repo.user_username, repo.slug), name)

        expect(listed(repo, other)).to eq(["Robot Arm"])
      end
    end
  end

  describe "the equipment links of a project page" do
    ["Laser Cutter", "Écran tactile", "Chrome browser.debugger API", " / Laser"].each do |name|
      it "lead from #{name} to a list with the project" do
        repo = create(:repository, title: "Robot Arm")
        Equipment.create!(repository: repo, name: name)
        other = create(:repository, title: "Laser Lamp")

        follow_link(repository_path(repo.user_username, repo.slug), name)

        expect(listed(repo, other)).to eq(["Robot Arm"])
      end
    end
  end

  # The categories got a French half in 2021: a project is filed under the name of its time.
  describe "a category whose name was English only and is now in both languages" do
    let!(:before) { create(:repository, title: "Filed Before", like: 3) }
    let!(:since) { create(:repository, title: "Filed Since", like: 2) }
    let!(:oldest) { create(:repository, title: "Filed First", category: "Virtual Reality", like: 1) }
    let!(:linked) { create(:repository, title: "Filed By Option", like: 0) }
    let!(:other) { create(:repository, title: "Filed Elsewhere", like: 9) }
    let!(:locked) { create(:repository, :private, title: "Filed Locked", like: 8) }

    before do
      option = CategoryOption.create!(name: "Virtual Reality / Realité virtuelle")
      Category.create!(repository: linked, name: "VR", category_option: option)
      Category.create!(repository: locked, name: "Virtual Reality")
      Category.create!(repository: before, name: "Virtual Reality")
      Category.create!(repository: since, name: "Virtual Reality / Realité virtuelle")
      Category.create!(repository: other, name: "Wearable")
    end

    def listed_projects = listed(before, since, oldest, linked, other, locked)

    it "has one page with the public projects of both names, of the option and of the old column" do
      get category_path(slug: "virtual-reality", sort: "most_likes")

      expect(listed_projects).to eq(["Filed Before", "Filed Since", "Filed First", "Filed By Option"])
    end

    it "narrows Explore to the same projects" do
      get explore_path(category: ["virtual-reality"], sort: "most_likes")

      expect(listed_projects).to eq(["Filed Before", "Filed Since", "Filed First", "Filed By Option"])
    end

    it "narrows the liked projects to those of the same projects that the member liked" do
      [before, oldest, linked, other, locked].each { |repo| Like.create!(user_id: member.id, repository_id: repo.id) }
      sign_in(member)

      get likes_user_path(member.username, category: "virtual-reality", sort: "most_likes")

      expect(response).to have_http_status(:ok)
      expect(listed_projects).to eq(["Filed Before", "Filed First", "Filed By Option"])
    end

    it "has the same page for an address in capitals" do
      get "/category/Virtual-Reality"

      expect(listed_projects).to contain_exactly("Filed Before", "Filed Since", "Filed First", "Filed By Option")
    end

    it "is linked from a project proposal filed under it" do
      proposal = create(:project_proposal, :approved)
      Category.create!(project_proposal: proposal, name: "Virtual Reality / Realité virtuelle")
      sign_in(create(:user, :admin))

      follow_link(project_proposal_path(proposal), "Virtual Reality / Realité virtuelle")

      expect(listed_projects).to contain_exactly("Filed Before", "Filed Since", "Filed First", "Filed By Option")
    end
  end
end
