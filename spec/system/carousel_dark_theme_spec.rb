# frozen_string_literal: true

require "rails_helper"

# The repository and project proposal galleries sit on an always-dark panel, so their
# white prev/next arrows must not be inverted by Bootstrap's dark theme.
RSpec.describe "Gallery arrows in the dark theme", type: :system, skip_bullet: true do
  let(:owner) { create(:user, :regular_user) }

  def arrow_filter(carousel)
    page.evaluate_script("getComputedStyle(document.querySelector('##{carousel} .carousel-control-next')).filter")
  end

  def visit_dark(path)
    visit "/robots.txt" # a cookie can only be set once the browser has a page on the app's domain
    page.driver.browser.manage.add_cookie(name: "theme", value: "dark", path: "/")
    visit path
    expect(page).to have_css("html[data-bs-theme='dark']")
  end

  it "keeps the repository gallery arrows white" do
    repository = create(:repository, :with_repo_files, owner: owner, users: [owner])
    visit_dark repository_path(owner.username, repository.id)
    expect(page).to have_css("#repositoryCarousel .carousel-control-next", visible: :all)
    expect(arrow_filter("repositoryCarousel")).to eq("none")
  end

  it "keeps the project proposal gallery arrows white" do
    proposal = create(:project_proposal, :with_repo_files, :approved)
    proposal.photos.attach(
      io: Rails.root.join("spec/support/assets/avatar.png").open,
      filename: "second.png",
      content_type: "image/png"
    )
    log_in_as(create(:user, :admin), to: root_path)
    visit_dark project_proposal_path(proposal)
    expect(page).to have_css("#proposalCarousel .carousel-control-next", visible: :all)
    expect(arrow_filter("proposalCarousel")).to eq("none")
  end
end
