# frozen_string_literal: true

require "rails_helper"

# The past attempts text and the links under it are saved together. Saving an edit that changes neither
# leaves what is stored as it was.
RSpec.describe "Project proposal past attempts", type: :system do
  let(:links) { %w[https://example.com/first https://example.com/second] }

  def editor(field) = find("trix-editor[input='project_proposal_#{field}']")

  def fill_in_who_and_what
    fill_in "project_proposal_username", with: "Zoe"
    fill_in "project_proposal_email", with: "zoe@example.com"
    fill_in "project_proposal_title", with: "Bench"
    fill_in "project_proposal_client", with: "City"
    editor(:client_background).send_keys("A town")
    editor(:description).send_keys("A bench")
  end

  def create_proposal_through_the_form
    visit new_project_proposal_path
    fill_in_who_and_what
    write_past_attempts("wood, steel")
    links.each { |link| add_link(link) }
    click_button "Create Project Proposal"
    expect(page).to have_text("Project proposal was successfully created.")
    ProjectProposal.sole
  end

  # Replaces the sentence a new proposal starts with.
  def write_past_attempts(text)
    expect(editor(:past_experiences)).to have_text("There has been no previous attempt")
    page.execute_script("arguments[0].editor.loadHTML('')", editor(:past_experiences))
    editor(:past_experiences).send_keys(text)
  end

  def add_link(link)
    click_button "Add a link"
    all(".main_ul input").last.set(link)
  end

  def save_without_changes(proposal)
    visit edit_project_proposal_path(proposal)
    expect(editor(:past_experiences)).to have_text("wood, steel")
    expect(page).to have_css(".main_ul input", minimum: links.size)
    click_button "Update Project Proposal"
    expect(page).to have_text("Project proposal was successfully updated.")
  end

  before { log_in_as(create(:user, :regular_user)) }

  it "keeps the text, the links and their order through two saves that change nothing" do
    proposal = create_proposal_through_the_form
    stored = "<div>wood, steel</div>|#{links.join(",")},"
    expect(proposal.past_experiences).to eq(stored)

    2.times do
      save_without_changes(proposal)
      expect(proposal.reload.past_experiences).to eq(stored)
    end
  end
end
