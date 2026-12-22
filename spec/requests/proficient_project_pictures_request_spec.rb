# frozen_string_literal: true

require "rails_helper"

# The project page lists the projects it requires and the ones that follow it, each with its picture.
# A project may have no picture (none is required, and each can be removed on the edit form); it is listed without one.
RSpec.describe "Proficient project page, pictures of the listed projects", type: :request do
  include ContentSpecHelpers

  let(:project) { create(:proficient_project, title: "Main project") }
  let(:required) { create(:proficient_project, title: "Required project") }
  let(:following) { create(:proficient_project, title: "Following project") }

  before do
    ProjectRequirement.create!(proficient_project: project, required_project: required)
    ProjectRequirement.create!(proficient_project: following, required_project: project)
    content_sign_in_as(:admin)
  end

  def pictures_of(listed)
    Nokogiri::HTML5(response.body).css("a[href='#{proficient_project_path(listed.id)}'] .projects-image")
  end

  def titles_listed
    Nokogiri::HTML5(response.body).css("h6 a, a h6").map { |node| node.text.strip }
  end

  it "lists projects without a picture by their titles" do
    get proficient_project_path(project)

    expect(response).to have_http_status(:ok)
    expect(titles_listed).to include("Required project", "Following project")
    expect(pictures_of(required)).to be_empty
    expect(pictures_of(following)).to be_empty
  end

  it "shows the picture of a listed project that has one" do
    create(:photo, proficient_project: required)
    create(:photo, proficient_project: following)

    get proficient_project_path(project)

    [required, following].each do |listed|
      styles = pictures_of(listed).map { |node| node["style"] }
      expect(styles).to contain_exactly(a_string_including("url(/rails/active_storage/"))
    end
  end
end
