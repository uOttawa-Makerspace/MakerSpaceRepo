# frozen_string_literal: true

require "rails_helper"

# The proposal form refuses to send a proposal with no client background or no description, says which is
# missing, and keeps the links typed under past experiences until the proposal is sent.
RSpec.describe "Project proposal form", type: :system do
  # What each editor holds in these examples.
  let(:stored) { { client_background: "A town", description: "A bench" } }

  let(:user) { create(:user, :regular_user) }

  def editor(field) = find("trix-editor[input='project_proposal_#{field}']")

  # Waits for the editor to show what it holds, then empties it as deleting all of it would.
  def empty(field)
    expect(editor(field)).to have_text(stored.fetch(field), exact: true)
    page.execute_script("arguments[0].editor.loadHTML('')", editor(field))
    expect(editor(field)).to have_text("", exact: true)
  end

  def fill_new_proposal
    fill_in "project_proposal_username", with: "Zoe"
    fill_in "project_proposal_email", with: "zoe@example.com"
    fill_in "project_proposal_title", with: "Bench"
    fill_in "project_proposal_client", with: "City"
    stored.each { |field, value| editor(field).send_keys(value) }
  end

  before { log_in_as(user) }

  { client_background: "Please enter client's background",
    description: "Please enter a description of your project" }.each do |field, message|
    it "keeps a new proposal with no #{field.to_s.humanize.downcase} on the form and says so" do
      visit new_project_proposal_path
      fill_new_proposal
      empty(field)
      click_button "Create Project Proposal"

      expect(page).to have_css(".invalid-feedback", text: message)
      expect(page).to have_current_path(new_project_proposal_path)
      expect(ProjectProposal.count).to eq(0)
    end

    it "keeps an edit that empties the #{field.to_s.humanize.downcase} on the form and says so" do
      proposal = create(:project_proposal, user: user, **stored)
      visit edit_project_proposal_path(proposal)
      empty(field)
      click_button "Update Project Proposal"

      expect(page).to have_css(".invalid-feedback", text: message)
      expect(page).to have_current_path(edit_project_proposal_path(proposal))
      expect(proposal.reload.public_send(field).to_s).to include(stored.fetch(field))
    end
  end

  it "keeps the typed links through a refused send and saves them with the completed proposal" do
    visit new_project_proposal_path
    fill_new_proposal
    empty(:description)
    click_button "Add a link"
    find(".main_ul input").set("https://example.com/bench")
    click_button "Create Project Proposal"
    expect(page).to have_css(".invalid-feedback", text: "Please enter a description of your project")
    expect(find(".main_ul input").value).to eq("https://example.com/bench")

    editor(:description).send_keys(stored.fetch(:description))
    click_button "Create Project Proposal"

    expect(page).to have_text("Project proposal was successfully created.")
    expect(ProjectProposal.sole.past_experiences).to end_with("|https://example.com/bench,")
  end
end
