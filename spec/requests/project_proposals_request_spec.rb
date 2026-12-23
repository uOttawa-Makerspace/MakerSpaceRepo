# frozen_string_literal: true

require "rails_helper"

# Chunk 16: ProjectProposalsController (HTTP contract).
#
# Gates: show (approved, or admin, or the owner), destroy (`return unless admin?`),
# params[:season/:year] (admin only); edit, update and revisions need sign-in and
# ownership or admin; approve and decline are admin-only. Guests get
# current_user = User.new (never nil), so the `current_user.nil?` captcha branch
# in #create does not run.
RSpec.describe "Project proposals (HTTP contract)", type: :request, mutant_expression: "ProjectProposalsController*" do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let(:other) { create(:user, :regular_user) }
  let!(:approved) { create(:project_proposal, :approved, user: owner, title: "Approved One") }
  let!(:pending) { create(:project_proposal, user: owner, title: "Pending One") }
  let!(:declined) { create(:project_proposal, :not_approved, user: owner, title: "Declined One") }

  def proposal_params(**over)
    { project_proposal: { title: "New Idea", description: "d", username: "Ann", email: "ann@example.com",
                          client: "ACME", client_type: "Individual / Individuel", client_interest: "Low",
                          client_background: "none", supervisor_background: "none",
                          equipments: "n/a", project_cost: 10 }.merge(over) }
  end

  # Every blob reads as one byte over the image cap, so no large file is written.
  def over_image_cap
    cap = SniffedUploadValidation::IMAGE_MAX_SIZE
    allow_any_instance_of(ActiveStorage::Blob).to receive(:byte_size).and_return(cap + 1)
  end

  # The id the edit form sends to remove the proposal's photo or file with this file name.
  def photo_id(filename, proposal = pending) = attachment_id(proposal.reload.photos, filename)

  def file_id(filename, proposal = pending) = attachment_id(proposal.reload.project_files, filename)

  def attachment_id(attached, filename)
    attached.attachments.find { |a| a.filename.to_s == filename }.id.to_s
  end

  describe "GET index", mutant_expression: "ProjectProposalsController#index" do
    it "shows only approved proposals to a guest" do
      get project_proposals_path
      expect(response).to have_http_status(:ok)
      # pending and declined proposals are not listed publicly
      expect(response.body).to include("Approved One")
      expect(response.body).not_to include("Pending One", "Declined One")
      get project_proposals_path, params: { status: %w[0 nil] }
      expect(response.body).not_to include("Pending One", "Declined One")
    end

    it "shows a regular user approved proposals plus their own, but not other users' pending ones" do
      content_login!(other)
      get project_proposals_path
      expect(response.body).to include("Approved One")
      expect(response.body).not_to include("Pending One", "Declined One")
      content_login!(owner)
      get project_proposals_path
      expect(response.body).to include("Approved One", "Pending One", "Declined One")
      get project_proposals_path, params: { status: %w[0 nil] }
      expect(response.body).to include("Pending One", "Declined One")
      expect(response.body).not_to include("Approved One")
    end

    it "shows staff only approved proposals and admins everything" do
      content_sign_in_as(:staff)
      get project_proposals_path
      expect(response.body).to include("Approved One")
      expect(response.body).not_to include("Pending One", "Declined One")
      content_sign_in_as(:admin)
      get project_proposals_path
      expect(response.body).to include("Approved One", "Pending One", "Declined One")
    end

    it "filters by status (1 approved, 0 declined, nil pending) and combinations" do
      content_sign_in_as(:admin)
      get project_proposals_path, params: { status: ["1"] }
      expect(response.body).to include("Approved One")
      expect(response.body).not_to include("Pending One", "Declined One")
      get project_proposals_path, params: { status: ["nil"] }
      expect(response.body).to include("Pending One")
      expect(response.body).not_to include("Approved One")
      get project_proposals_path, params: { status: %w[0 nil] }
      expect(response.body).to include("Pending One", "Declined One")
      expect(response.body).not_to include("Approved One")
    end

    it "filters by several numeric statuses, and by approved and pending together" do
      content_sign_in_as(:admin)
      get project_proposals_path, params: { status: %w[0 1] }
      expect(response.body).to include("Approved One", "Declined One")
      expect(response.body).not_to include("Pending One")
      get project_proposals_path, params: { status: %w[1 nil] }
      expect(response.body).to include("Approved One", "Pending One")
      expect(response.body).not_to include("Declined One")
      get project_proposals_path, params: { status: "0" }
      expect(response.body).to include("Declined One")
      expect(response.body).not_to include("Approved One", "Pending One")
    end

    it "ignores a semester whose year is missing or not positive" do
      approved.update_columns(season: ProjectProposal.seasons[:fall], year: 2024)
      content_sign_in_as(:admin)
      %w[fall fall_0 fall_-1].each do |semester|
        get project_proposals_path, params: { semester: semester }
        expect(response.body).to include("Approved One", "Pending One", "Declined One")
      end
    end

    it "searches by title and filters by semester" do
      approved.update_columns(season: ProjectProposal.seasons[:fall], year: 2024)
      create(:project_proposal, :approved, title: "Zebra Crossing")
      get project_proposals_path, params: { query: "zebra" }
      expect(response.body).to include("Zebra Crossing")
      expect(response.body).not_to include("Pending One", "Approved One")
      get project_proposals_path, params: { semester: "fall_2024" }
      expect(response.body).to include("Approved One")
      expect(response.body).not_to include("Pending One")
      content_sign_in_as(:admin)
      get project_proposals_path, params: { semester: "bogus_xx" }
      expect(response.body).to include("Pending One")
    end
  end

  describe "GET show", mutant_expression: "ProjectProposalsController#show" do
    it "renders an approved proposal for a guest" do
      get project_proposal_path(approved)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Approved One")
    end

    it "writes the budget as $1500 in English and 1 500 $ in French" do
      approved.update_columns(prototype_cost: 1500, project_cost: 20)
      get project_proposal_path(approved, locale: "en")
      expect(response.body).to include("$1,500").and include("$20")
      get project_proposal_path(approved, locale: "fr")
      expect(response.body).to include("1\u00A0500\u00A0$").and include("20\u00A0$")
    end

    it "links the web addresses under past attempts and shows any other text as it is" do
      addresses = ["https://example.com/a", "http://example.com/b", "https://fr.example.com/wiki/Énergie"]
      others = ["example.com/c", "ftp://example.com/d", "mailto:someone", "notes:our wiki"]
      approved.update!(past_experiences: "Two tries|#{(addresses + others).join(',')},")

      get project_proposal_path(approved)

      expect(response).to have_http_status(:ok)
      attempts = Nokogiri::HTML(response.body).at_xpath("//div[contains(@class, 'card')][div[text()='Past attempts']]")
      expect(attempts.css("a").map { |a| [a.text, a["href"]] }).to eq(addresses.map { |address| [address, address] })
      expect(attempts.text).to include("Two tries", *others)
    end

    it "finds a proposal by slug or by id" do
      get project_proposal_path(approved)
      expect(response).to have_http_status(:ok)
    end

    [[:pending, "pending"], [:declined, "declined"]].each do |name, label|
      it "redirects a guest and a stranger away from a #{label} proposal" do
        pp = send(name)
        get project_proposal_path(pp)
        expect(response).to redirect_to(project_proposals_path)
        expect(flash[:alert]).to eq("You are not allowed to access this pending project proposal.")
        content_login!(other)
        get project_proposal_path(pp)
        expect(response).to redirect_to(project_proposals_path)
      end

      it "renders a #{label} proposal for its owner and for admin, but not for staff" do
        pp = send(name)
        content_login!(owner)
        get project_proposal_path(pp)
        expect(response).to have_http_status(:ok)
      end
    end

    # a guest has no id, and neither does a proposal a guest made, so a missing owner must never match
    it "redirects a guest away from a pending proposal another guest made" do
      guest_made = create(:project_proposal, user: nil, title: "Guest Made Pending")
      get project_proposal_path(guest_made)
      expect(response).to redirect_to(project_proposals_path)
      expect(flash[:alert]).to eq("You are not allowed to access this pending project proposal.")
    end

    it "admin sees a pending proposal; staff does not" do
      content_sign_in_as(:staff)
      get project_proposal_path(pending)
      expect(response).to redirect_to(project_proposals_path)
      content_sign_in_as(:admin)
      get project_proposal_path(pending)
      expect(response).to have_http_status(:ok)
    end

    context "revisions listed on an approved proposal (visibility as the index)" do
      let!(:rev_pending) { create(:project_proposal, user: other, linked_project_proposal: approved, title: "Revision Pending Other") }
      let!(:rev_approved) { create(:project_proposal, :approved, user: other, linked_project_proposal: approved, title: "Revision Approved Other") }
      let!(:rev_own) { create(:project_proposal, user: owner, linked_project_proposal: approved, title: "Revision Own Pending") }

      it "shows a guest only approved revisions" do
        get project_proposal_path(approved)
        expect(response.body).to include("Revision Approved Other")
        expect(response.body).not_to include("Revision Pending Other", "Revision Own Pending")
      end

      it "shows the viewer their own pending revision but not other users'" do
        content_login!(owner)
        get project_proposal_path(approved)
        expect(response.body).to include("Revision Approved Other", "Revision Own Pending")
        expect(response.body).not_to include("Revision Pending Other")
      end

      it "shows an admin every revision, and staff only the approved one" do
        content_sign_in_as(:staff)
        get project_proposal_path(approved)
        expect(response.body).not_to include("Revision Pending Other")
        content_sign_in_as(:admin)
        get project_proposal_path(approved)
        expect(response.body).to include("Revision Pending Other", "Revision Own Pending", "Revision Approved Other")
      end
    end

    it "redirects with 'not found' for an unknown id (no 404)" do
      get project_proposal_path("nope")
      expect(response).to redirect_to(project_proposals_path)
      expect(flash[:alert]).to eq("Project proposal not found")
    end

    it "lists the repositories linked to the proposal, with sorting" do
      create(:repository, owner: owner, title: "Linked Repo", project_proposal_id: approved.id)
      get project_proposal_path(approved, sort: "most_likes")
      expect(response.body).to include("Linked Repo")
    end
  end

  describe "GET show: linked repositories", mutant_expression: "ProjectProposalsController#show" do
    let(:repo_owner) { create(:user, :regular_user) }
    let!(:public_repo) do
      create(:repository, owner: repo_owner, title: "Open Linked Repo", project_proposal_id: approved.id)
    end
    let!(:private_repo) do
      create(:repository, :private, owner: repo_owner, title: "Secret Linked Repo", project_proposal_id: approved.id)
    end

    def expect_cards(visible:, hidden: [])
      get project_proposal_path(approved)
      expect(response).to have_http_status(:ok)
      visible.each { |t| expect(response.body).to include(t) }
      hidden.each { |t| expect(response.body).not_to include(t) }
    end

    it "lists only the public repository to a guest" do
      expect_cards(visible: ["Open Linked Repo"], hidden: ["Secret Linked Repo"])
    end

    it "lists only the public repository to an unrelated signed-in user" do
      content_login!(other)
      expect_cards(visible: ["Open Linked Repo"], hidden: ["Secret Linked Repo"])
    end

    it "lists both to the private repository's owner" do
      content_login!(repo_owner)
      expect_cards(visible: ["Open Linked Repo", "Secret Linked Repo"])
    end

    it "lists both to a member of the private repository" do
      private_repo.users << other
      content_login!(other)
      expect_cards(visible: ["Open Linked Repo", "Secret Linked Repo"])
    end

    it "lists both to staff (the A7 gate)" do
      content_login!(create(:user, :staff))
      expect_cards(visible: ["Open Linked Repo", "Secret Linked Repo"])
    end

    it "lists both to an admin" do
      content_login!(create(:user, :admin))
      expect_cards(visible: ["Open Linked Repo", "Secret Linked Repo"])
    end

    it "lists the private repository after its password was entered in this session" do
      private_repo.update_columns(password: BCrypt::Password.create("pw1234"))
      post pass_authenticate_repository_path(private_repo.user_username, private_repo.id), params: { password: "pw1234" }
      expect_cards(visible: ["Open Linked Repo", "Secret Linked Repo"])
    end

    it "still paginates the filtered scope" do
      10.times { |i| create(:repository, owner: repo_owner, title: "Bulk Repo #{i}", project_proposal_id: approved.id) }
      get project_proposal_path(approved)
      expect(response.body).not_to include("Secret Linked Repo")
      get project_proposal_path(approved, page: 2)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("Secret Linked Repo")
    end
  end

  describe "GET new / edit", mutant_expression: ["ProjectProposalsController#new", "ProjectProposalsController#edit"] do
    it "renders new for a guest" do
      get new_project_proposal_path
      expect(response).to have_http_status(:ok)
    end

    it "sends a guest to the login page instead of rendering edit" do
      get edit_project_proposal_path(pending)
      # edit requires sign-in, then ownership or admin
      expect(response).to redirect_to(login_path(back_to: edit_project_proposal_path(pending)))
      expect(response.body).not_to include(pending.email)
    end

    it "refuses edit to a stranger and to staff" do
      [create(:user, :regular_user), create(:user, :staff)].each do |user|
        content_login!(user)
        get edit_project_proposal_path(pending)
        expect(response).to redirect_to(project_proposals_path)
        expect(flash[:alert]).to eq("You are not allowed to modify this project proposal.")
      end
    end

    it "renders edit for the owner and for an admin" do
      content_login!(owner)
      get edit_project_proposal_path(pending)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(pending.email)
      content_sign_in_as(:admin)
      get edit_project_proposal_path(pending)
      expect(response).to have_http_status(:ok)
    end

    it "shows each stored photo on edit with an empty alt, beside its visible file name" do
      pending.photos.attach(io: File.open(Rails.root.join("spec/support/assets/avatar.png")),
                            filename: "avatar.png", content_type: "image/png")
      content_login!(owner)
      get edit_project_proposal_path(pending)
      preview = Nokogiri::HTML(response.body).at_css(".file-upload-item-preview")
      expect(preview.at_css("img")["alt"]).to eq("")
      expect(preview.text).to include("avatar.png")
    end

    it "gives each stored photo and file on edit a remove button named for it, in English and French" do
      pending.photos.attach(io: File.open(Rails.root.join("spec/support/assets/avatar.png")),
                            filename: "avatar.png", content_type: "image/png")
      pending.project_files.attach(io: StringIO.new("plan"), filename: "plan.txt", content_type: "text/plain")
      content_login!(owner)
      get edit_project_proposal_path(pending)
      page = Nokogiri::HTML(response.body)
      photo = page.at_css("button[aria-label='Delete avatar.png']")
      file = page.at_css("button[aria-label='Delete plan.txt']")
      expect(photo["data-removal-list-id-param"]).to eq(pending.photos.attachments.first.id.to_s)
      expect(file["data-removal-list-id-param"]).to eq(pending.project_files.attachments.first.id.to_s)
      expect([photo["type"], file["type"]]).to eq(%w[button button])
      expect(page.at_css("input[type='hidden'][name='deleteimages']")).to be_present
      expect(page.at_css("input[type='hidden'][name='deletefiles']")).to be_present
      get edit_project_proposal_path(pending, locale: "fr")
      expect(Nokogiri::HTML(response.body).at_css("button[aria-label='Supprimer plan.txt']")).to be_present
    end

    it "lists no stored files on edit when the proposal has none" do
      content_login!(owner)
      get edit_project_proposal_path(pending)
      expect(Nokogiri::HTML(response.body).at_css("input[name='deletefiles']")).to be_nil
    end

    it "always sends the category field, so clearing every category is submitted" do
      content_login!(owner)
      get edit_project_proposal_path(pending)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("input[type='hidden'][name='project_proposal[categories][]'][value='']")).to be_present
    end
  end

  describe "proposal addresses" do
    let(:edited) do
      create(:project_proposal, user: owner, title: "Before").tap { |pp| pp.update!(title: "After Edit") }
    end
    let(:canonical) { "/project_proposals/#{edited.id}-after-edit" }
    let(:old_dotted) { "/project_proposals/#{edited.id}.after-edit" }

    before { content_login!(owner) }

    it "builds the address from the id and the title" do
      expect(project_proposal_path(edited)).to eq(canonical)
      expect(edit_project_proposal_path(edited)).to eq("#{canonical}/edit")
    end

    it "shows and edits the proposal at the canonical address" do
      get canonical
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("After Edit")
      get "#{canonical}/edit"
      expect(response).to have_http_status(:ok)
    end

    [["a stale title", "-before", :found], ["the old dotted form", ".after-edit", :moved_permanently],
     ["the bare id", "", :found]].each do |label, suffix, status|
      it "moves #{label} to the canonical address for show and edit, keeping the query string" do
        get "/project_proposals/#{edited.id}#{suffix}?sort=newest&locale=en"
        expect(response).to have_http_status(status)
        expect(response).to redirect_to("#{canonical}?sort=newest&locale=en")
        get "/project_proposals/#{edited.id}#{suffix}/edit"
        expect(response).to have_http_status(status)
        expect(response).to redirect_to("#{canonical}/edit")
      end
    end

    it "does not loop when a title is renamed and renamed back" do
      edited.update!(title: "B Title")
      edited.update!(title: "After Edit")
      get canonical
      expect(response).to have_http_status(:ok)
      get "/project_proposals/#{edited.id}-b-title"
      expect(response).to have_http_status(:found)
      expect(response).to redirect_to(canonical)
    end

    it "moves a changed title to a new address and the old address to it" do
      old_path = project_proposal_path(edited)
      edited.update!(title: "Third Title")
      get old_path
      expect(response).to have_http_status(:found)
      expect(response).to redirect_to("/project_proposals/#{edited.id}-third-title")
    end

    it "uses the id alone when the title has no letters or digits" do
      edited.update!(title: "!!!")
      expect(project_proposal_path(edited)).to eq("/project_proposals/#{edited.id}")
      get project_proposal_path(edited)
      expect(response).to have_http_status(:ok)
    end

    it "answers JSON by id, by the canonical address and by the old dotted form, without moving" do
      ["#{edited.id}.json", "#{edited.id}-after-edit.json", "#{edited.id}.after-edit.json"].each do |id|
        get "/project_proposals/#{id}"
        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq("application/json")
      end
    end

    it "gives the canonical address in the url of the JSON representation" do
      get "/project_proposals/#{edited.id}.json"
      expect(response.parsed_body["url"]).to eq("/project_proposals/#{edited.id}-after-edit.json")
    end

    it "does not move a pending proposal's address for someone who may not see it" do
      content_login!(other)
      get "/project_proposals/#{pending.id}"
      expect(response).to redirect_to(project_proposals_path)
      expect(response).to have_http_status(:found)
      get "/project_proposals/#{pending.id}/edit"
      expect(response).to redirect_to(project_proposals_path)
      expect(response).to have_http_status(:found)
    end

    it "updates the proposal at the old forms without moving" do
      patch old_dotted, params: { project_proposal: { title: "Third Title" } }
      expect(edited.reload.title).to eq("Third Title")
      expect(response).to redirect_to("/project_proposals/#{edited.id}-third-title")
      expect(response).to have_http_status(:found)
      patch "/project_proposals/#{edited.id}", params: { project_proposal: { title: "Fourth Title" } }
      expect(edited.reload.title).to eq("Fourth Title")
    end

    it "deletes the proposal at the old forms without moving" do
      old_dotted
      content_sign_in_as(:admin)
      expect { delete old_dotted }.to change(ProjectProposal, :count).by(-1)
      expect(response).to redirect_to(project_proposals_path)
    end

    it "sends an unknown id back to the list" do
      get "/project_proposals/0-nothing"
      expect(response).to redirect_to(project_proposals_path)
      expect(flash[:alert]).to eq("Project proposal not found")
    end

    it "does not read digits followed by letters as an id" do
      get "/project_proposals/#{edited.id}x"
      expect(response).to redirect_to(project_proposals_path)
    end
  end

  describe "POST create", mutant_expression: "ProjectProposalsController#create" do
    it "lets a guest create a proposal" do
      expect { post project_proposals_path, params: proposal_params }.to change(ProjectProposal, :count).by(1)
      pp = ProjectProposal.find_by(title: "New Idea")
      expect(pp.user_id).to be_nil
      expect(pp.approved).to be_nil
      expect(response).to redirect_to(project_proposal_path(pp))
      expect(flash[:notice]).to eq("Project proposal was successfully created.")
    end

    it "refuses a project type the form does not offer with a message and creates nothing" do
      expect { post project_proposals_path, params: proposal_params(project_type: "Other") }.not_to change(ProjectProposal, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to include("Project type must be one of the project types the form offers")
    end

    it "refuses a client type the form does not offer with a message and creates nothing" do
      expect { post project_proposals_path, params: proposal_params(client_type: "individual") }.not_to change(ProjectProposal, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to include("Client type must be one of the client types the form offers")
    end

    it "checks the captcha for a guest and creates nothing when it fails" do
      allow(TurnstileHelper).to receive(:verification_enabled?).and_return(true)
      siteverify = stub_request(:post, TurnstileHelper::TURNSTILE_SITEVERIFY_ENDPOINT)
                   .to_return(status: 200, body: { success: false }.to_json)
      expect { post project_proposals_path, params: proposal_params }.not_to change(ProjectProposal, :count)
      expect(siteverify).to have_been_requested.once
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "does not ask a signed-in user for the captcha" do
      allow(TurnstileHelper).to receive(:verification_enabled?).and_return(true)
      content_login!(owner)
      expect { post project_proposals_path, params: proposal_params }.to change(ProjectProposal, :count).by(1)
    end

    # test env uses :null_store (never counts), so back the limiter's store with a counter
    it "allows 10 creations an hour per visitor, then redirects with an alert and creates nothing" do
      counts = Hash.new(0)
      allow(RateLimitCounter).to receive(:increment) { |key, *| counts[key] += 1 }
      10.times { |i| post project_proposals_path, params: proposal_params(title: "Idea #{i}") }
      expect { post project_proposals_path, params: proposal_params(title: "One more") }.not_to change(ProjectProposal, :count)
      expect(response).to redirect_to(project_proposals_path)
      expect(flash[:alert]).to eq("Too many requests, please try again later.")
    end

    it "sets user_id from the session and emails makerlab@uottawa.ca" do
      content_login!(owner)
      ActionMailer::Base.deliveries.clear
      perform_enqueued_jobs { post project_proposals_path, params: proposal_params }
      pp = ProjectProposal.find_by(title: "New Idea")
      expect(pp.user_id).to eq(owner.id)
      expect(ActionMailer::Base.deliveries.map(&:to)).to eq([["makerlab@uottawa.ca"]])
      expect(ActionMailer::Base.deliveries.last.subject).to eq("New Project Proposal")
    end

    # The mail is queued after the proposal is stored, so a delivery failure neither fails the request nor undoes
    # the proposal.
    it "stores the proposal and redirects when the new-proposal mail cannot be delivered" do
      content_login!(owner)
      allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_raise(Net::SMTPFatalError, "550 rejected")
      expect { post project_proposals_path, params: proposal_params }.to change(ProjectProposal, :count).by(1)
      pp = ProjectProposal.find_by!(title: "New Idea")
      expect(response).to redirect_to(project_proposal_path(pp))

      # the failure only surfaces when the queued job runs, and leaves the proposal as it was
      expect { perform_enqueued_jobs }.to raise_error(Net::SMTPFatalError)
      expect(ProjectProposal.find_by!(title: "New Idea")).to eq(pp)
    end

    it "ignores submitted approved/admin_id/user_id: a guest cannot self-approve" do
      post project_proposals_path, params: proposal_params(approved: "approved", admin_id: owner.id, user_id: other.id)
      pp = ProjectProposal.find_by(title: "New Idea")
      # :approved/:admin_id/:user_id are not permitted; only approve/decline set review fields
      expect(pp.approved).to be_nil
      expect(pp.admin_id).to be_nil
      expect(pp.user_id).to be_nil
    end

    it "a signed-in user cannot self-approve or set the owner on create" do
      content_login!(owner)
      post project_proposals_path, params: proposal_params(approved: "approved", admin_id: owner.id, user_id: other.id)
      expect(ProjectProposal.find_by(title: "New Idea")).to have_attributes(approved: nil, admin_id: nil, user_id: owner.id)
    end

    it "cannot link a new proposal to someone else's as its 'revision'" do
      content_login!(other)
      post project_proposals_path, params: proposal_params(linked_project_proposal_id: pending.id)
      expect(ProjectProposal.find_by(title: "New Idea").linked_project_proposal_id).to be_nil
    end

    it "an admin cannot set review fields through create either" do
      content_sign_in_as(:admin)
      post project_proposals_path, params: proposal_params(approved: "approved", admin_id: owner.id)
      expect(ProjectProposal.find_by(title: "New Idea")).to have_attributes(approved: nil, admin_id: nil)
    end

    it "ignores approved sent as the numeric string '1' instead of 500ing" do
      expect { post project_proposals_path, params: proposal_params(approved: 1) }.to change(ProjectProposal, :count).by(1)
      expect(ProjectProposal.find_by(title: "New Idea").approved).to be_nil
    end

    it "refuses a season outside the list from an admin with a message and creates nothing" do
      content_sign_in_as(:admin)
      expect { post project_proposals_path, params: proposal_params(season: "spring", year: 2024) }
        .not_to change(ProjectProposal, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to include("Season Selection is not valid.")
    end

    it "only admins can set season and year" do
      post project_proposals_path, params: proposal_params(season: "fall", year: 2024)
      expect(ProjectProposal.find_by(title: "New Idea").attributes.values_at("season", "year")).to eq([nil, nil])
      content_sign_in_as(:admin)
      post project_proposals_path, params: proposal_params(title: "Admin Idea", season: "fall", year: 2024)
      expect(ProjectProposal.find_by(title: "Admin Idea").attributes.values_at("season", "year")).to eq(["fall", 2024])
    end

    it "answers JSON with the redirect uri" do
      post project_proposals_path(format: :json), params: proposal_params
      expect(response.parsed_body).to eq("redirect_uri" => project_proposal_path(ProjectProposal.find_by(title: "New Idea")))
    end

    it "re-renders new with 422 and an alert when invalid, sending no mail" do
      ActionMailer::Base.deliveries.clear
      expect { perform_enqueued_jobs { post project_proposals_path, params: proposal_params(title: "", project_cost: -1) } }
        .not_to change(ProjectProposal, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to start_with("The project proposal was not created. Veuillez entrer le titre du projet")
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "shows the creation error only on the page that re-renders new" do
      post project_proposals_path, params: proposal_params(title: "", project_cost: -1)
      expect(response.body).to include("The project proposal was not created.")
      get new_project_proposal_path
      expect(response.body).not_to include("The project proposal was not created.")
    end

    it "shows the captcha error only on the page that re-renders new" do
      allow_any_instance_of(ProjectProposalsController).to receive(:verify_turnstile).and_return(false)
      post project_proposals_path, params: proposal_params
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Captcha error, please try again")
      get new_project_proposal_path
      expect(response.body).not_to include("Captcha error")
    end

    it "JSON validation errors are keyed by attribute" do
      post project_proposals_path(format: :json), params: proposal_params(title: "")
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body.keys).to include("title")
    end

    it "creates categories (max 5)" do
      post project_proposals_path, params: proposal_params(categories: %w[a b c d e f])
      expect(ProjectProposal.find_by(title: "New Idea").categories.pluck(:name)).to match_array(%w[a b c d e])
    end

    it "creates no category from the empty value the form sends with no selection" do
      post project_proposals_path, params: proposal_params(categories: ["", "a"])
      expect(ProjectProposal.find_by(title: "New Idea").categories.pluck(:name)).to eq(["a"])
    end

    # ProjectProposal validates project_files (sniffed type + size) in the model
    it "attaches up to 5 images and any number of allowed files" do
      files = [content_pdf_upload, content_named_upload("a.stl", content: "solid x\nfacet normal 0 0 0\n", type: "model/stl")]
      imgs = Array.new(6) { content_png_upload }
      post project_proposals_path, params: { images: imgs, files: files }.merge(proposal_params)
      pp = ProjectProposal.find_by(title: "New Idea")
      expect(pp.photos.count).to eq(5)
      expect(pp.project_files.map { |f| f.filename.to_s }).to contain_exactly("RepoFile1.pdf", "a.stl")
    end

    it "stores nothing when one file is refused, names it, and keeps the typed values in the form" do
      ActionMailer::Base.deliveries.clear
      files = [content_named_upload("run.exe", type: "application/x-msdownload"), content_named_upload("ok.txt", content: "tiny")]
      expect { perform_enqueued_jobs { post project_proposals_path, params: { images: [content_png_upload], files: files }.merge(proposal_params(categories: %w[a])) } }
        .not_to change { [ProjectProposal.count, Category.count, ActiveStorage::Attachment.count] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("The project proposal was not saved because the type or size of these files is not allowed: run.exe.")
      expect(response.body).to include('value="New Idea"')
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "caps the refused-names flash so many long names cannot overflow the cookie session" do
      files = Array.new(12) { |i| content_named_upload("#{'x' * 200}#{i}.exe", type: "application/x-msdownload") }
      expect { post project_proposals_path, params: { files: files }.merge(proposal_params) }.not_to change(ProjectProposal, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert].length).to be < 400
      expect(flash[:alert]).to include("and 7 more")
    end

    it "stores nothing when the model refuses a file the pre-check let through, and gives the model's reason" do
      allow_any_instance_of(ProjectProposal).to receive(:sniffed_upload_problems).and_return([])
      files = [content_named_upload("run.exe", type: "application/x-msdownload")]
      expect { post project_proposals_path, params: { files: files }.merge(proposal_params(categories: %w[a])) }
        .not_to change { [ProjectProposal.count, Category.count, ActiveStorage::Attachment.count] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to start_with("The project proposal was not saved. ")
      expect(flash[:alert]).to include("run.exe has a file type that is not allowed")
      expect(response.body).to include('value="New Idea"')
    end

    it "answers JSON with the refused file when one is refused" do
      files = [content_named_upload("run.exe", type: "application/x-msdownload")]
      post project_proposals_path(format: :json), params: { files: files }.merge(proposal_params)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["project_files"].join).to include("run.exe")
    end

    it "keeps the success notice when every file was accepted" do
      post project_proposals_path, params: { files: [content_named_upload("ok.txt", content: "tiny")] }.merge(proposal_params)
      expect(flash[:notice]).to eq("Project proposal was successfully created.")
      expect(flash[:alert]).to be_blank
    end

    it "ignores a file param that is a string (signed id) instead of an upload" do
      post project_proposals_path, params: { files: ["not-an-upload"] }.merge(proposal_params)
      expect(response).to have_http_status(:found)
      expect(ProjectProposal.find_by(title: "New Idea").project_files).not_to be_attached
    end

    it "does not store an executable disguised as a pdf" do
      exe = "MZ" + ("\x00" * 200)
      files = [content_named_upload("ok.txt", content: "tiny"), content_named_upload("fake.pdf", content: exe, type: "application/pdf")]
      expect { post project_proposals_path, params: { files: files }.merge(proposal_params) }.not_to change(ProjectProposal, :count)
      expect(flash[:alert]).to include("fake.pdf")
    end

    it "does not store a file over the size cap" do
      stub_const("ProjectProposal::MAX_PROJECT_FILE_SIZE", 20.bytes)
      files = [content_named_upload("ok.txt", content: "tiny"), content_named_upload("big.txt", content: "x" * 21)]
      expect { post project_proposals_path, params: { files: files }.merge(proposal_params) }.not_to change(ProjectProposal, :count)
      expect(flash[:alert]).to include("big.txt")
    end

    it "model: invalid project_files make the proposal invalid" do
      pp = build(:project_proposal)
      pp.project_files.attach(content_named_upload("run.exe", type: "application/x-msdownload"))
      expect(pp).not_to be_valid
      expect(pp.errors[:project_files].join).to include("run.exe")
    end

    it "sanitizes path-like attachment names" do
      post project_proposals_path, params: { files: [content_named_upload("../../etc/passwd.txt")] }.merge(proposal_params)
      name = ProjectProposal.find_by(title: "New Idea").project_files.first.filename.to_s
      expect(name).not_to include("/")
    end

    def junk_png
      content_named_upload("x.png", content: "junk", type: "image/png")
    end

    def expect_create_refused(params)
      ActionMailer::Base.deliveries.clear
      expect { perform_enqueued_jobs { post project_proposals_path, params: params } }
        .not_to change { [ProjectProposal.count, Category.count, ActiveStorage::Attachment.count] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include('value="New Idea"')
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "stores nothing and sends no mail when an image in the legacy field is unreadable" do
      expect_create_refused({ images: [junk_png] }.merge(proposal_params))
    end

    it "stores nothing when an image in the form's photos field is unreadable" do
      expect_create_refused(proposal_params(photos: ["", content_png_upload, junk_png], categories: %w[a]))
    end

    it "stores nothing when a photo is named by the signed id of a stored file that is not an image" do
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\n"), filename: "a.pdf")
      expect_create_refused(proposal_params(photos: [blob.signed_id]))
    end

    it "stores nothing when a photo is named by a signed id that does not resolve" do
      expect_create_refused(proposal_params(photos: ["not-a-signed-id"]))
    end

    it "stores nothing when a photo is named by the signed id of an unreadable image" do
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("junk"), filename: "x.png", content_type: "image/png")
      expect_create_refused(proposal_params(photos: [blob.signed_id]))
    end

    it "stores nothing when a photo is named by the signed id of a file missing from storage" do
      blob = ActiveStorage::Blob.create_and_upload!(io: Rails.root.join("spec/support/assets/avatar.png").open, filename: "a.png")
      blob.service.delete(blob.key)
      expect_create_refused(proposal_params(photos: [blob.signed_id]))
    end

    it "stores no file named by the signed id of an executable in the project_files field" do
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("MZ" + ("\x00" * 200)), filename: "run.exe", content_type: "application/x-msdownload")
      expect { post project_proposals_path, params: proposal_params(project_files: [blob.signed_id]) }
        .not_to change { ActiveStorage::Attachment.where(name: "project_files").count }
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "stores a new proposal's slug as '<id>.<title>'" do
      post project_proposals_path, params: proposal_params(title: "Zed Title")
      created = ProjectProposal.find_by(title: "Zed Title")
      expect(created.slug).to eq("#{created.id}.zed-title")
    end

    it "attaches a stored image named by its signed id" do
      blob = ActiveStorage::Blob.create_and_upload!(io: Rails.root.join("spec/support/assets/avatar.png").open, filename: "a.png")
      post project_proposals_path, params: proposal_params(photos: ["", blob.signed_id])
      expect(ProjectProposal.find_by(title: "New Idea").photos.blobs).to eq([blob])
    end

    it "attaches the images sent in the form's photos field" do
      post project_proposals_path, params: proposal_params(photos: ["", content_png_upload])
      expect(ProjectProposal.find_by(title: "New Idea").photos.count).to eq(1)
    end

    describe "photos over the image size cap" do
      before { over_image_cap }

      it "refuses a create whose form photos field holds one, and stores nothing" do
        expect_create_refused(proposal_params(photos: ["", content_png_upload], categories: %w[a]))
        expect(response.body).to include("is too large")
      end

      it "refuses a create whose legacy images field holds one, and stores nothing" do
        expect_create_refused({ images: [content_png_upload] }.merge(proposal_params(categories: %w[a])))
        expect(response.body).to include("is too large")
      end
    end

    it "refuses a create when the model refuses a photo of the legacy images field, and stores nothing" do
      allow_any_instance_of(ActiveStorage::Attached::Many).to receive(:attach).and_return(false)
      expect_create_refused({ images: [content_png_upload] }.merge(proposal_params(categories: %w[a])))
    end

    it "re-renders the form without the unsaved photos when a create with photos is invalid" do
      expect_create_refused(proposal_params(username: "", photos: ["", content_png_upload]))
    end

    it "keeps the typed values without the photos when a guest fails the captcha" do
      allow(TurnstileHelper).to receive(:verification_enabled?).and_return(true)
      stub_request(:post, TurnstileHelper::TURNSTILE_SITEVERIFY_ENDPOINT).to_return(status: 200, body: { success: false }.to_json)
      expect_create_refused(proposal_params(photos: ["", content_png_upload], categories: %w[a]))
      expect(response.body).to include("Captcha error, please try again")
    end

    it "stores nothing when a category cannot be stored" do
      allow_any_instance_of(Category).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
      expect { post project_proposals_path, params: { images: [content_png_upload] }.merge(proposal_params(categories: %w[a])) }
        .not_to change { [ProjectProposal.count, ActiveStorage::Attachment.count] }
      # the error is raised, so it is answered by the error page after the create has rolled back
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "creates one proposal when the form is sent again after a refusal" do
      post project_proposals_path, params: { files: [content_named_upload("run.exe", type: "application/x-msdownload")] }.merge(proposal_params)
      expect { post project_proposals_path, params: { files: [content_named_upload("ok.txt", content: "tiny")] }.merge(proposal_params) }
        .to change(ProjectProposal, :count).by(1)
      expect(ProjectProposal.where(title: "New Idea").count).to eq(1)
      expect(flash[:notice]).to eq("Project proposal was successfully created.")
    end

    it "an unparseable youtube link is nulled" do
      post project_proposals_path, params: proposal_params(youtube_link: "https://google.ca")
      expect(ProjectProposal.find_by(title: "New Idea").youtube_link).to be_nil
    end
  end

  describe "PATCH update", mutant_expression: "ProjectProposalsController#update" do
    it "refuses a project type the form does not offer with a message and keeps the stored one" do
      pending.update_column(:project_type, "N/A | S/O")
      content_login!(owner)
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Changed", project_type: "Other" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to include("Project type must be one of the project types the form offers")
      expect(pending.reload).to have_attributes(title: "Pending One", project_type: "N/A | S/O")
    end

    it "refuses an edit whose form photos field has an unreadable image, and saves nothing" do
      content_login!(owner)
      junk = content_named_upload("x.png", content: "junk", type: "image/png")
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Changed", photos: ["", junk] } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(pending.reload.title).to eq("Pending One")
      expect(pending.photos).not_to be_attached
    end

    it "refuses an edit with a photo over the image size cap in either photo field, and saves nothing" do
      content_login!(owner)
      over_image_cap
      [{ project_proposal: { title: "Changed", photos: ["", content_png_upload] } },
       { project_proposal: { title: "Changed" }, images: [content_png_upload] }].each do |params|
        patch project_proposal_path(pending.id), params: params
        expect(response).to have_http_status(:unprocessable_content)
        expect(flash[:alert]).to include("is too large")
        expect(pending.reload.title).to eq("Pending One")
        expect(pending.photos).not_to be_attached
      end
    end

    it "saves an edit that sends back a stored photo already over the image size cap" do
      content_login!(owner)
      pending.photos.attach(content_png_upload)
      pending.photos.first.blob.update!(byte_size: SniffedUploadValidation::IMAGE_MAX_SIZE * 2)
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed", photos: ["", pending.photos.first.signed_id] } }
      expect(pending.reload.title).to eq("Changed")
      expect(pending.photos.count).to eq(1)
    end

    it "re-renders the form with the stored photos when an edit with a new photo is invalid" do
      content_login!(owner)
      pending.photos.attach(content_png_upload)
      kept = pending.photos.first.signed_id
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "", photos: ["", kept, content_png_upload] } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(kept)
      expect(pending.reload.photos.count).to eq(1)
    end

    it "keeps the stored photos it is sent back by signed id without reading them again" do
      content_login!(owner)
      pending.photos.attach(content_png_upload)
      kept = pending.photos.first.signed_id
      expect(FastImage).not_to receive(:size)
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Changed", photos: ["", kept] } }
      expect(pending.reload.title).to eq("Changed")
      expect(pending.photos.count).to eq(1)
    end

    it "refuses an update with a refused file, names it in the alert and gives no success notice" do
      content_login!(owner)
      files = [content_named_upload("run.exe", type: "application/x-msdownload")]
      patch project_proposal_path(pending), params: { project_proposal: { title: "Pending One" }, files: files }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:notice]).to be_blank
      expect(flash[:alert]).to include("run.exe")
      expect(pending.reload.project_files).not_to be_attached
    end

    it "attaches none of the files and saves nothing when one new file is refused and one is good" do
      content_login!(owner)
      files = [content_named_upload("run.exe", type: "application/x-msdownload"), content_named_upload("ok.txt", content: "tiny")]
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Changed" }, files: files }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to include("run.exe")
      expect(flash[:alert]).not_to include("ok.txt")
      expect(pending.reload.project_files).not_to be_attached
      expect(pending.title).to eq("Pending One")
    end

    it "does not let a guest rewrite a proposal" do
      patch project_proposal_path(pending), params: { project_proposal: { title: "Hijacked" } }
      # update requires sign-in, then ownership or admin
      expect(response).to redirect_to(login_path)
      expect(pending.reload.title).to eq("Pending One")
    end

    it "does not let a stranger or staff rewrite a proposal" do
      [create(:user, :regular_user), create(:user, :staff)].each do |user|
        content_login!(user)
        patch project_proposal_path(pending), params: { project_proposal: { title: "Hijacked" } }
        expect(response).to redirect_to(project_proposals_path)
        expect(flash[:alert]).to eq("You are not allowed to modify this project proposal.")
        patch project_proposal_path(pending, format: :json), params: { project_proposal: { title: "Hijacked" } }
        expect(response).to have_http_status(:forbidden)
        expect(pending.reload.title).to eq("Pending One")
      end
    end

    it "lets the owner and an admin edit" do
      content_login!(owner)
      patch project_proposal_path(pending), params: { project_proposal: { title: "Owner Edit" } }
      expect(response).to redirect_to(project_proposal_path(pending.reload))
      expect(flash[:notice]).to eq("Project proposal was successfully updated.")
      content_sign_in_as(:admin)
      patch project_proposal_path(pending), params: { project_proposal: { title: "Admin Edit" } }
      expect(pending.reload.title).to eq("Admin Edit")
    end

    it "an owner's edit of an approved proposal sends it back to pending and drops it from the public list" do
      content_login!(owner)
      patch project_proposal_path(approved), params: { project_proposal: { title: "Approved Reworked" } }
      expect(approved.reload).to have_attributes(approved: nil, admin_id: nil, title: "Approved Reworked")
      expect(flash[:notice]).to include("needs to be re-approved by an admin")
      reset!
      get project_proposals_path
      expect(response.body).not_to include("Approved Reworked")
    end

    it "an admin sees the re-pended proposal in the Pending Decision filter" do
      approved.update!(user: owner)
      content_login!(owner)
      patch project_proposal_path(approved), params: { project_proposal: { title: "Approved Reworked" } }
      content_sign_in_as(:admin)
      get project_proposals_path, params: { status: ["nil"] }
      expect(response.body).to include("Approved Reworked")
    end

    it "an admin's edit keeps an approved proposal approved" do
      admin = content_sign_in_as(:admin)
      approved.update_columns(admin_id: admin.id)
      patch project_proposal_path(approved), params: { project_proposal: { title: "Admin Tweak" } }
      expect(approved.reload).to have_attributes(approved: "approved", admin_id: admin.id, title: "Admin Tweak")
      expect(flash[:notice]).to eq("Project proposal was successfully updated.")
    end

    it "an owner's edit of a pending proposal keeps it pending" do
      content_login!(owner)
      patch project_proposal_path(pending), params: { project_proposal: { title: "Pending Reworked" } }
      expect(pending.reload.approved).to be_nil
      expect(flash[:notice]).to eq("Project proposal was successfully updated.")
    end

    it "the owner cannot reassign user_id or set review fields through mass assignment" do
      content_login!(owner)
      patch project_proposal_path(pending),
            params: { project_proposal: { user_id: other.id, approved: "approved", admin_id: owner.id } }
      expect(pending.reload).to have_attributes(user_id: owner.id, approved: nil, admin_id: nil)
    end

    it "the owner cannot re-link their proposal to someone else's" do
      content_login!(owner)
      patch project_proposal_path(pending), params: { project_proposal: { linked_project_proposal_id: approved.id } }
      expect(pending.reload.linked_project_proposal_id).to be_nil
    end

    it "an admin cannot mass-assign review fields on update either" do
      content_sign_in_as(:admin)
      patch project_proposal_path(pending), params: { project_proposal: { title: "Edited", approved: "approved", user_id: other.id } }
      expect(pending.reload).to have_attributes(title: "Edited", approved: nil, user_id: owner.id)
    end

    it "replaces categories, JSON answers with the uri" do
      content_login!(owner)
      Category.create!(name: "Old", project_proposal_id: pending.id)
      patch project_proposal_path(pending, format: :json),
            params: { project_proposal: { title: "Retitled", categories: %w[New] } }
      expect(pending.reload.categories.pluck(:name)).to eq(["New"])
      expect(response.parsed_body).to eq("redirect_uri" => project_proposal_path(pending))
    end

    it "keeps the categories, photos and files when the update is refused with new categories submitted" do
      content_login!(owner)
      Category.create!(name: "Old", project_proposal_id: pending.id)
      pending.photos.attach(io: File.open(Rails.root.join("spec/support/assets/avatar.png")), filename: "keep.png", content_type: "image/png")
      pending.project_files.attach(io: StringIO.new("tiny"), filename: "keep.txt", content_type: "text/plain")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "", categories: %w[New] },
                      deleteimages: [photo_id("keep.png")], deletefiles: [file_id("keep.txt")] }
      expect(response).to have_http_status(:unprocessable_content)
      pending.reload
      expect(pending.categories.pluck(:name)).to eq(["Old"])
      expect(pending.photos.map { |p| p.filename.to_s }).to eq(["keep.png"])
      expect(pending.project_files.map { |f| f.filename.to_s }).to eq(["keep.txt"])
    end

    it "attaches no file named by the signed id of an executable in the project_files field" do
      content_login!(owner)
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("MZ" + ("\x00" * 200)), filename: "run.exe", content_type: "application/x-msdownload")
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Changed", project_files: [blob.signed_id] } }
      expect(pending.reload.project_files).not_to be_attached
    end

    it "keeps the categories when the update is refused with none submitted" do
      content_login!(owner)
      Category.create!(name: "Old", project_proposal_id: pending.id)
      patch project_proposal_path(pending), params: { project_proposal: { title: "" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(pending.reload.categories.pluck(:name)).to eq(["Old"])
    end

    it "keeps an approved proposal approved and its categories when a non-admin edit is refused" do
      content_login!(owner)
      Category.create!(name: "Old", project_proposal_id: approved.id)
      patch project_proposal_path(approved), params: { project_proposal: { title: "", categories: %w[New] } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(approved.reload.categories.pluck(:name)).to eq(["Old"])
      expect(approved.approved).to eq("approved")
    end

    it "sets the categories as submitted on a valid update, and keeps them when the field is not sent" do
      content_login!(owner)
      Category.create!(name: "Old", project_proposal_id: pending.id)
      patch project_proposal_path(pending), params: { project_proposal: { title: "Fine", categories: %w[A B] } }
      expect(pending.reload.categories.pluck(:name)).to match_array(%w[A B])
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Finer" } }
      expect(pending.reload.title).to eq("Finer")
      expect(pending.categories.pluck(:name)).to match_array(%w[A B])
    end

    it "keeps the categories when a JSON update does not send the field" do
      content_login!(owner)
      Category.create!(name: "Old", project_proposal_id: pending.id)
      patch project_proposal_path(pending, format: :json), params: { project_proposal: { title: "Retitled" } }
      expect(response.parsed_body).to eq("redirect_uri" => project_proposal_path(pending.reload))
      expect(pending.categories.pluck(:name)).to eq(["Old"])
    end

    it "clears the categories when the form sends an empty selection" do
      content_login!(owner)
      Category.create!(name: "Old", project_proposal_id: pending.id)
      patch project_proposal_path(pending), params: { project_proposal: { title: "Fine", categories: [""] } }
      expect(response).to redirect_to(project_proposal_path(pending.reload))
      expect(pending.categories).to be_empty
    end

    it "re-slugs to '<id>.<title>' on update" do
      content_login!(owner)
      patch project_proposal_path(pending), params: { project_proposal: { title: "Zed Title" } }
      expect(pending.reload.slug).to eq("#{pending.id}.zed-title")
    end

    it "adds and deletes attachments by attachment id" do
      content_login!(owner)
      pending.photos.attach(io: File.open(Rails.root.join("spec/support/assets/avatar.png")), filename: "keep.png", content_type: "image/png")
      pending.photos.attach(io: File.open(Rails.root.join("spec/support/assets/avatar.png")), filename: "drop.png", content_type: "image/png")
      patch project_proposal_path(pending),
            params: { project_proposal: { title: "T" },
                      deleteimages: [photo_id("drop.png")], files: [content_pdf_upload] }
      pending.reload
      expect(pending.photos.map { |p| p.filename.to_s }).to eq(["keep.png"])
      expect(pending.project_files.map { |f| f.filename.to_s }).to eq(["RepoFile1.pdf"])
      patch project_proposal_path(pending),
            params: { project_proposal: { title: "T" }, deletefiles: [pending.project_files.first.id.to_s] }
      expect(pending.reload.project_files.count).to eq(0)
    end
  end

  describe "PATCH update with attachment changes", mutant_expression: "ProjectProposalsController#update" do
    def attach_png(proposal, name)
      proposal.photos.attach(io: File.open(Rails.root.join("spec/support/assets/avatar.png")), filename: name, content_type: "image/png")
    end

    def unreadable_image
      content_named_upload("broken.png", content: "not an image", type: "image/png")
    end

    before { content_login!(owner) }

    def photo_names
      pending.reload.photos.map { |p| p.filename.to_s }
    end

    def file_names
      pending.reload.project_files.map { |f| f.filename.to_s }
    end

    it "removes one photo and adds another in one valid edit" do
      attach_png(pending, "drop.png")
      attach_png(pending, "keep.png")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed" }, deleteimages: [photo_id("drop.png")],
                      images: [content_png_upload] }
      expect(photo_names).to match_array(%w[keep.png avatar.png])
      expect(pending.title).to eq("Changed")
    end

    it "does not remove a newly attached photo that shares a name with one marked for removal" do
      attach_png(pending, "avatar.png")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed" }, deleteimages: [photo_id("avatar.png")],
                      images: [content_png_upload] }
      expect(photo_names).to eq(["avatar.png"])
      expect(pending.photos.count).to eq(1)
    end

    it "refuses the edit and keeps everything when a new photo is unreadable" do
      attach_png(pending, "drop.png")
      Category.create!(name: "Old", project_proposal_id: pending.id)
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed", categories: %w[New] },
                      deleteimages: [photo_id("drop.png")], images: [content_png_upload, unreadable_image] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("The project proposal was not updated. Photos could not be read as images")
      expect(photo_names).to eq(["drop.png"])
      expect(pending.title).to eq("Pending One")
      expect(pending.categories.pluck(:name)).to eq(["Old"])
    end

    it "shows the refusal message only on the page that refuses the edit" do
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("The project proposal was not updated.")
      get edit_project_proposal_path(pending)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("The project proposal was not updated.")
    end

    it "shows the refused files message only on the page that refuses the edit" do
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed" }, files: [content_named_upload("run.exe", type: "application/x-msdownload")] }
      expect(response.body).to include("The project proposal was not saved because the type or size")
      get edit_project_proposal_path(pending)
      expect(response.body).not_to include("The project proposal was not saved")
    end

    it "names both causes when a new photo is unreadable and a new file is refused, and saves nothing" do
      attach_png(pending, "drop.png")
      Category.create!(name: "Old", project_proposal_id: pending.id)
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed", categories: %w[New] }, deleteimages: [photo_id("drop.png")],
                      images: [unreadable_image], files: [content_named_upload("run.exe", type: "application/x-msdownload")] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq(
        "The project proposal was not saved because the type or size of these files is not allowed: run.exe. " \
        "Photos could not be read as images."
      )
      expect(photo_names).to eq(["drop.png"])
      expect(file_names).to be_empty
      expect(pending.title).to eq("Pending One")
      expect(pending.categories.pluck(:name)).to eq(["Old"])
    end

    it "shows the typed title on the form when a new photo is unreadable, without saving it" do
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Typed Title" }, images: [unreadable_image] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Typed Title")
      expect(pending.reload.title).to eq("Pending One")
    end

    it "shows the typed values on the form when validation refuses the edit" do
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "", description: "Typed Description" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Typed Description")
      expect(pending.reload.description).not_to eq("Typed Description")
    end

    it "keeps the file marked for removal and shows the typed title when a new file is refused" do
      pending.project_files.attach(io: StringIO.new("old"), filename: "drop.txt", content_type: "text/plain")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Typed Title" }, deletefiles: [file_id("drop.txt")],
                      files: [content_named_upload("run.exe", type: "application/x-msdownload")] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Typed Title")
      expect(file_names).to eq(["drop.txt"])
      expect(pending.title).to eq("Pending One")
    end

    it "keeps the photo marked for removal when a new file is refused" do
      attach_png(pending, "drop.png")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed" },
                      deleteimages: [photo_id("drop.png")], images: [content_png_upload],
                      files: [content_named_upload("run.exe", type: "application/x-msdownload")] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(photo_names).to eq(["drop.png"])
    end

    it "answers a refused file edit with the errors as JSON" do
      patch project_proposal_path(pending.id, format: :json),
            params: { project_proposal: { title: "Changed" }, files: [content_named_upload("run.exe", type: "application/x-msdownload")] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["project_files"].join).to include("run.exe")
    end

    it "caps the refused names in the alert" do
      files = Array.new(12) { |i| content_named_upload("#{'x' * 200}#{i}.exe", type: "application/x-msdownload") }
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Changed" }, files: files }
      expect(flash[:alert].length).to be < 400
      expect(flash[:alert]).to include("and 7 more")
    end

    context "when the model rejects a file the pre-check let through" do
      before { allow_any_instance_of(ProjectProposal).to receive(:sniffed_upload_problems).and_return([]) }

      let(:bad_file) { content_named_upload("run.exe", type: "application/x-msdownload") }

      it "re-renders the edit form with the typed title and the refused file's name, and saves nothing" do
        pending.project_files.attach(io: StringIO.new("old"), filename: "drop.txt", content_type: "text/plain")
        Category.create!(name: "Old", project_proposal_id: pending.id)
        patch project_proposal_path(pending.id),
              params: { project_proposal: { title: "Typed Title", categories: %w[New] },
                        deletefiles: [file_id("drop.txt")], files: [bad_file] }
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Typed Title")
        expect(response.body).to include("run.exe")
        expect(response.body).to include('name="project_proposal[title]"')
        expect(flash[:alert]).to include("The project proposal was not saved")
        expect(pending.reload.title).to eq("Pending One")
        expect(file_names).to eq(["drop.txt"])
        expect(pending.categories.pluck(:name)).to eq(["Old"])
      end

      it "links to the stored address of the proposal, not one built from the typed title" do
        pending.update!(title: "Stored Title")
        stored_path = project_proposal_path(pending.reload)
        patch stored_path, params: { project_proposal: { title: "Typed Title" }, files: [bad_file] }
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(%(href="#{stored_path}"))
        expect(response.body).not_to include("typed-title")
      end

      it "shows only the stored photos on the form when new photos came with the rejected file" do
        attach_png(pending, "stored.png")
        new_photo = Rack::Test::UploadedFile.new(Rails.root.join("spec/support/assets/avatar.png"), "image/png", original_filename: "newphoto.png")
        patch project_proposal_path(pending.id),
              params: { project_proposal: { title: "Typed Title" }, images: [new_photo], files: [bad_file] }
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Typed Title")
        expect(response.body).to include("stored.png")
        expect(response.body).not_to include("newphoto.png")
        expect(photo_names).to eq(["stored.png"])
        expect(pending.title).to eq("Pending One")
      end

      it "answers JSON clients with the project_files error" do
        patch project_proposal_path(pending.id, format: :json), params: { project_proposal: { title: "Changed" }, files: [bad_file] }
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["project_files"].join).to include("run.exe")
        expect(pending.reload.title).to eq("Pending One")
        expect(pending.project_files).not_to be_attached
      end
    end

    it "answers a refused photo edit with the errors as JSON" do
      attach_png(pending, "drop.png")
      patch project_proposal_path(pending.id, format: :json),
            params: { project_proposal: { title: "Changed" },
                      deleteimages: [photo_id("drop.png")], images: [unreadable_image] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body).to have_key("photos")
      expect(photo_names).to eq(["drop.png"])
    end

    it "removes one file and adds another in one valid edit" do
      pending.project_files.attach(io: StringIO.new("old"), filename: "drop.txt", content_type: "text/plain")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed" }, deletefiles: [file_id("drop.txt")],
                      files: [content_named_upload("new.txt", content: "new")] }
      expect(file_names).to eq(["new.txt"])
    end

    it "removes only the file named when the removal is sent as a single value" do
      pending.project_files.attach(io: StringIO.new("a"), filename: "a.txt", content_type: "text/plain")
      pending.project_files.attach(io: StringIO.new("aa"), filename: "aa.txt", content_type: "text/plain")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed" }, deletefiles: file_id("aa.txt") }
      expect(file_names).to eq(["a.txt"])
    end

    it "removes only the photo named when the removal is sent as a single value" do
      attach_png(pending, "p.png")
      attach_png(pending, "pp.png")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed" }, deleteimages: photo_id("pp.png") }
      expect(photo_names).to eq(["p.png"])
    end

    it "removes only the ticked photo when another photo has the same file name" do
      attach_png(pending, "same.png")
      attach_png(pending, "same.png")
      kept, ticked = pending.reload.photos.attachments.sort_by(&:id)
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Changed" }, deleteimages: [ticked.id.to_s] }
      expect(pending.reload.photos.attachments.map(&:id)).to eq([kept.id])
    end

    it "removes no photo or file of another proposal ticked by id" do
      theirs = create(:project_proposal, :approved, user: other)
      attach_png(theirs, "theirs.png")
      theirs.project_files.attach(io: StringIO.new("theirs"), filename: "theirs.txt", content_type: "text/plain")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed" }, deleteimages: [photo_id("theirs.png", theirs)],
                      deletefiles: [file_id("theirs.txt", theirs)] }
      expect(response).to redirect_to(project_proposal_path(pending.reload))
      expect(theirs.reload.photos.map { |p| p.filename.to_s }).to eq(["theirs.png"])
      expect(theirs.project_files.map { |f| f.filename.to_s }).to eq(["theirs.txt"])
    end

    it "removes the ticked photos when their ids come comma-joined in one value" do
      attach_png(pending, "one.png")
      attach_png(pending, "two.png")
      attach_png(pending, "keep.png")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed" },
                      deleteimages: "#{photo_id('one.png')},#{photo_id('two.png')}," }
      expect(photo_names).to eq(["keep.png"])
    end

    it "removes no attachment named by its file name instead of its id" do
      attach_png(pending, "same.png")
      attach_png(pending, "same.png")
      pending.project_files.attach(io: StringIO.new("old"), filename: "same.txt", content_type: "text/plain")
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Changed" }, deleteimages: ["same.png"], deletefiles: ["same.txt"] }
      expect(response).to redirect_to(project_proposal_path(pending.reload))
      expect(photo_names).to eq(%w[same.png same.png])
      expect(file_names).to eq(["same.txt"])
    end

    it "keeps the file marked for removal when the proposal is refused" do
      pending.project_files.attach(io: StringIO.new("old"), filename: "drop.txt", content_type: "text/plain")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "" }, deletefiles: [file_id("drop.txt")],
                      files: [content_named_upload("new.txt", content: "new")] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(file_names).to eq(["drop.txt"])
    end

    it "keeps the proposal, its categories and the files marked for removal when an upload fails to attach" do
      pending.project_files.attach(io: StringIO.new("old"), filename: "drop.txt", content_type: "text/plain")
      Category.create!(name: "Old", project_proposal_id: pending.id)
      allow_any_instance_of(ProjectProposal).to receive(:sniffed_upload_problems).and_raise(ActiveStorage::IntegrityError)
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed", categories: %w[New] },
                      deletefiles: [file_id("drop.txt")], files: [content_named_upload("new.txt", content: "new")] }
      expect(response).to have_http_status(:internal_server_error)
      expect(file_names).to eq(["drop.txt"])
      expect(pending.title).to eq("Pending One")
      expect(pending.categories.pluck(:name)).to eq(["Old"])
    end

    it "rolls the edit back when a category cannot be stored" do
      Category.create!(name: "Old", project_proposal_id: pending.id)
      allow_any_instance_of(Category).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Changed", categories: %w[New] } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(pending.reload.title).to eq("Pending One")
      expect(pending.categories.pluck(:name)).to eq(["Old"])
    end
  end

  describe "DELETE destroy", mutant_expression: "ProjectProposalsController#destroy" do
    it "sends guests to login and owners and staff home with the no-access message" do
      [nil, owner, create(:user, :staff)].each do |user|
        content_login!(user) if user
        expect { delete project_proposal_path(pending) }.not_to change(ProjectProposal, :count)
        expect(URI(response.location).path).to eq(user ? root_path : login_path)
        expect(flash[:alert]).to eq(user ? "You don't have access to that page." : nil)
      end
    end

    it "answers 403 to JSON when not an admin" do
      content_login!(owner)
      expect { delete project_proposal_path(pending, format: :json) }.not_to change(ProjectProposal, :count)
      expect(response).to have_http_status(:forbidden)
    end

    it "deletes for an admin, both routes, cascading joins and categories, not repositories" do
      content_sign_in_as(:admin)
      ProjectJoin.create!(project_proposal_id: pending.id, user_id: owner.id)
      Category.create!(name: "c", project_proposal_id: pending.id)
      repo = create(:repository, owner: owner, project_proposal_id: pending.id)
      expect { delete project_proposal_path(pending) }
        .to change(ProjectProposal, :count).by(-1).and change(ProjectJoin, :count).by(-1).and change(Category, :count).by(-1)
      expect(response).to redirect_to(project_proposals_url)
      expect(flash[:notice]).to eq("Project proposal was successfully deleted.")
      expect(Repository.exists?(repo.id)).to be(true)
      expect { delete project_proposal_path(approved) }.to change(ProjectProposal, :count).by(-1)
    end

    it "answers 204 for JSON when admin" do
      content_sign_in_as(:admin)
      delete project_proposal_path(pending, format: :json)
      expect(response).to have_http_status(:no_content)
      expect(ProjectProposal.exists?(pending.id)).to be(false)
    end
  end

  describe "POST approve / decline",
    mutant_expression: ["ProjectProposalsController#approve", "ProjectProposalsController#decline"] do
    it "sends a guest to login and changes nothing" do
      post approve_project_proposals_path, params: { id: pending.id }
      # approve/decline are admin-only
      expect(response).to redirect_to(login_path)
      post decline_project_proposals_path, params: { id: approved.id }
      expect(response).to redirect_to(login_path)
      expect(pending.reload.approved).to be_nil
      expect(approved.reload.approved).to eq("approved")
    end

    it "refuses regular users, the proposal owner and staff" do
      [other, owner, create(:user, :staff)].each do |user|
        content_login!(user)
        post approve_project_proposals_path, params: { id: pending.id }
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
        post decline_project_proposals_path, params: { id: approved.id }
        expect(response).to redirect_to(root_path)
      end
      expect(pending.reload).to have_attributes(approved: nil, admin_id: nil)
      expect(approved.reload.approved).to eq("approved")
    end

    it "records the admin as reviewer on approve and decline, and sends no email" do
      admin = content_sign_in_as(:admin)
      ActionMailer::Base.deliveries.clear
      post approve_project_proposals_path, params: { id: pending.id }
      expect(pending.reload).to have_attributes(approved: "approved", admin_id: admin.id)
      expect(response).to redirect_to(project_proposals_url)
      expect(flash[:notice]).to eq("Project Proposal Approved")
      post decline_project_proposals_path, params: { id: pending.id }
      expect(pending.reload).to have_attributes(approved: "not_approved", admin_id: admin.id)
      expect(flash[:notice]).to eq("Project Proposal Declined")
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "approve is not idempotent-guarded: an admin re-approving a declined proposal flips it back, overwriting the reviewer" do
      content_sign_in_as(:admin)
      post decline_project_proposals_path, params: { id: pending.id }
      post approve_project_proposals_path, params: { id: pending.id }
      expect(pending.reload.approved).to eq("approved")
    end

    it "404s for an unknown id" do
      content_sign_in_as(:admin)
      post approve_project_proposals_path, params: { id: 0 }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "a file shared by a revision and its original proposal" do
    before do
      content_login!(owner)
      pending.project_files.attach(io: StringIO.new("shared bytes"), filename: "shared.txt", content_type: "text/plain")
      pending.photos.attach(io: File.open(Rails.root.join("spec/support/assets/avatar.png")), filename: "shared.png", content_type: "image/png")
      post create_revision_project_proposals_path, params: { old_project_proposal_id: pending.id }
    end

    let(:revision) { ProjectProposal.find_by!(linked_project_proposal_id: pending.id) }

    it "keeps the revision's file in storage and downloadable when the original drops it" do
      expect(revision.project_files.first.blob_id).to eq(pending.project_files.first.blob_id)
      perform_enqueued_jobs do
        patch project_proposal_path(pending.id),
              params: { project_proposal: { title: "Changed" }, deletefiles: [file_id("shared.txt")] }
      end
      expect(pending.reload.project_files.count).to eq(0)
      expect(revision.reload.project_files.map { |f| f.filename.to_s }).to eq(["shared.txt"])
      expect(revision.project_files.first.download).to eq("shared bytes")
    end

    it "keeps the revision's photo in storage when the original drops it" do
      perform_enqueued_jobs do
        patch project_proposal_path(pending.id),
              params: { project_proposal: { title: "Changed" }, deleteimages: [photo_id("shared.png")] }
      end
      expect(pending.reload.photos.count).to eq(0)
      expect(revision.reload.photos.first.download).to eq(File.binread(Rails.root.join("spec/support/assets/avatar.png")))
    end

    it "keeps the original's file when the revision drops it" do
      perform_enqueued_jobs do
        patch project_proposal_path(revision.id),
              params: { project_proposal: { title: "Changed" }, deletefiles: [file_id("shared.txt", revision)] }
      end
      expect(revision.reload.project_files.count).to eq(0)
      expect(pending.reload.project_files.first.download).to eq("shared bytes")
    end

    it "purges the stored file once the last proposal using it drops it" do
      blob = pending.project_files.first.blob
      perform_enqueued_jobs do
        patch project_proposal_path(pending.id),
              params: { project_proposal: { title: "Changed" }, deletefiles: [file_id("shared.txt")] }
      end
      perform_enqueued_jobs do
        patch project_proposal_path(revision.id),
              params: { project_proposal: { title: "Changed" }, deletefiles: [file_id("shared.txt", revision)] }
      end
      expect(ActiveStorage::Blob.exists?(blob.id)).to be(false)
    end

    it "keeps the revision's files when the original proposal is deleted" do
      revision
      content_login!(create(:user, :admin))
      perform_enqueued_jobs { delete project_proposal_path(pending.id) }
      expect(revision.reload.project_files.first.download).to eq("shared bytes")
    end
  end

  describe "POST create_revision", mutant_expression: "ProjectProposalsController#create_revision" do
    it "sends a guest to login and clones nothing" do
      expect { post create_revision_project_proposals_path, params: { old_project_proposal_id: pending.id } }
        .not_to change(ProjectProposal, :count)
      # create_revision requires sign-in and ownership of the original (or admin)
      expect(response).to redirect_to(login_path)
    end

    it "refuses a stranger and staff, for pending and approved originals alike" do
      [other, create(:user, :staff)].each do |user|
        content_login!(user)
        [pending, approved].each do |pp|
          expect { post create_revision_project_proposals_path, params: { old_project_proposal_id: pp.id } }
            .not_to change(ProjectProposal, :count)
          expect(response).to redirect_to(project_proposals_path)
          expect(flash[:alert]).to eq("You are not allowed to create a revision of this project proposal.")
        end
      end
    end

    it "refuses a member who joined the proposal but does not own it" do
      ProjectJoin.create!(project_proposal_id: approved.id, user_id: other.id)
      content_login!(other)
      expect { post create_revision_project_proposals_path, params: { old_project_proposal_id: approved.id } }
        .not_to change(ProjectProposal, :count)
      expect(response).to redirect_to(project_proposals_path)
      expect(flash[:alert]).to eq("You are not allowed to create a revision of this project proposal.")
    end

    it "lets the owner revise their pending proposal and an admin revise any" do
      content_login!(owner)
      expect { post create_revision_project_proposals_path, params: { old_project_proposal_id: pending.id } }
        .to change(ProjectProposal, :count).by(1)
      rev = ProjectProposal.find_by(title: "Revision of Pending One")
      expect(rev).to have_attributes(linked_project_proposal_id: pending.id, user_id: owner.id, approved: nil, admin_id: nil, email: pending.email)
      expect(response).to redirect_to(project_proposal_path(rev))
      expect(flash[:notice]).to eq("The project proposal revision has been successfully created.")
      admin = content_sign_in_as(:admin)
      expect { post create_revision_project_proposals_path, params: { old_project_proposal_id: declined.id } }
        .to change(ProjectProposal, :count).by(1)
      expect(ProjectProposal.find_by(title: "Revision of Declined One").user_id).to eq(admin.id)
    end

    it "sets the owner, copies photos, files (shared blobs) and categories, and sends NO email" do
      approved.photos.attach(io: File.open(Rails.root.join("spec/support/assets/avatar.png")), filename: "a.png", content_type: "image/png")
      approved.project_files.attach(io: File.open(Rails.root.join("spec/support/assets/RepoFile1.pdf")), filename: "f.pdf", content_type: "application/pdf")
      Category.create!(name: "cat", project_proposal_id: approved.id)
      content_login!(owner)
      ActionMailer::Base.deliveries.clear
      post create_revision_project_proposals_path(format: :json), params: { old_project_proposal_id: approved.id }
      rev = ProjectProposal.find_by(linked_project_proposal_id: approved.id)
      expect(rev.user_id).to eq(owner.id)
      expect(rev.photos.first.blob_id).to eq(approved.photos.first.blob_id)
      expect(rev.project_files.first.blob_id).to eq(approved.project_files.first.blob_id)
      expect(rev.categories.pluck(:name)).to eq(["cat"])
      expect(response.parsed_body).to eq("redirect_uri" => project_proposal_path(rev))
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    context "when copying the categories is refused after the proposal, photos and files are stored" do
      before do
        avatar = File.open(Rails.root.join("spec/support/assets/avatar.png"))
        approved.photos.attach(io: avatar, filename: "a.png", content_type: "image/png")
        approved.project_files.attach(io: StringIO.new("kept bytes"), filename: "f.txt", content_type: "text/plain")
        Category.create!(name: "cat", project_proposal_id: approved.id)
        content_login!(owner)
        # A category has no validation and a foreign key a form cannot break, so the refusal is stubbed at the
        # model's boundary.
        allow(Category).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(Category.new))
      end

      it "stores no revision, attachment or category, and tells the user" do
        expect { post create_revision_project_proposals_path, params: { old_project_proposal_id: approved.id } }
          .not_to(change { [ProjectProposal.count, ActiveStorage::Attachment.count, Category.count] })
        expect(response).to redirect_to(project_proposal_path(approved))
        expect(flash[:alert]).to eq("The revision was not created.")
        expect(ProjectProposal.where(linked_project_proposal_id: approved.id)).to be_empty
      end

      it "leaves the original's photos, files, categories and stored bytes as they were" do
        post create_revision_project_proposals_path, params: { old_project_proposal_id: approved.id }
        approved.reload
        expect(approved.photos.count).to eq(1)
        expect(approved.project_files.first.download).to eq("kept bytes")
        expect(approved.categories.pluck(:name)).to eq(["cat"])
        expect(approved.photos.first.blob.service.exist?(approved.photos.first.blob.key)).to be(true)
      end

      it "gives a JSON caller the same refusal as a redirect" do
        post create_revision_project_proposals_path(format: :json), params: { old_project_proposal_id: approved.id }
        expect(response).to redirect_to(project_proposal_path(approved))
        expect(ProjectProposal.where(linked_project_proposal_id: approved.id)).to be_empty
      end
    end

    it "does not carry over season/year/approval (a revision starts unreviewed)" do
      approved.update_columns(season: ProjectProposal.seasons[:fall], year: 2024)
      content_login!(owner)
      post create_revision_project_proposals_path, params: { old_project_proposal_id: approved.id }
      rev = ProjectProposal.find_by(linked_project_proposal_id: approved.id)
      expect(rev.attributes.values_at("season", "year", "approved", "admin_id")).to eq([nil, nil, nil, nil])
    end

    it "redirects back with an alert for a missing or unknown id" do
      content_login!(owner)
      post create_revision_project_proposals_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("The project proposal to copy for a revision could not be found.")
      post create_revision_project_proposals_path, params: { old_project_proposal_id: 0 }
      expect(response).to redirect_to(root_path)
    end
  end

  describe "join / unjoin",
    mutant_expression: [
      "ProjectProposalsController#join_project_proposal",
      "ProjectProposalsController#unjoin_project_proposal",
    ] do
    it "sends a guest to login and stores no join" do
      expect { post join_project_proposal_project_proposals_path, params: { project_proposal_id: approved.id } }
        .not_to change(ProjectJoin, :count)
      # join requires sign-in and an approved proposal
      expect(response).to redirect_to(login_path)
    end

    # neither changes state on a GET any more
    it "neither joins nor unjoins on a plain GET" do
      join = ProjectJoin.create!(project_proposal_id: approved.id, user_id: owner.id)
      content_login!(owner)
      expect { get "/project_proposals/join_project_proposal", params: { project_proposal_id: approved.id } }
        .not_to change(ProjectJoin, :count)
      expect { get "/project_proposals/unjoin_project_proposal", params: { project_proposal_id: approved.id, project_join_id: join.id } }
        .not_to change(ProjectJoin, :count)
      expect(ProjectJoin.exists?(join.id)).to be(true)
    end

    it "joins as the signed-in user, once; the second time alerts" do
      content_login!(other)
      expect { post join_project_proposal_project_proposals_path, params: { project_proposal_id: approved.id } }
        .to change { ProjectJoin.where(user_id: other.id).count }.by(1)
      expect { post join_project_proposal_project_proposals_path, params: { project_proposal_id: approved.id } }
        .not_to change(ProjectJoin, :count)
      expect(flash[:alert]).to eq("You already joined this project.")
    end

    it "cannot join a pending or declined proposal" do
      content_login!(other)
      [pending, declined].each do |pp|
        expect { post join_project_proposal_project_proposals_path, params: { project_proposal_id: pp.id } }
          .not_to change(ProjectJoin, :count)
        expect(response).to redirect_to(project_proposals_path)
        expect(flash[:alert]).to eq("You can only join an approved project proposal.")
      end
    end

    it "does not let a guest remove a join" do
      join = ProjectJoin.create!(project_proposal_id: approved.id, user_id: owner.id)
      delete unjoin_project_proposal_project_proposals_path, params: { project_proposal_id: approved.id, project_join_id: join.id }
      expect(response.location).to start_with(login_url)
      expect(ProjectJoin.exists?(join.id)).to be(true)
    end

    it "does not let a stranger or staff remove someone else's join" do
      join = ProjectJoin.create!(project_proposal_id: approved.id, user_id: owner.id)
      [other, create(:user, :staff)].each do |user|
        content_login!(user)
        delete unjoin_project_proposal_project_proposals_path,
            params: { project_proposal_id: approved.id, project_join_id: join.id }
        # only the join's own user (or an admin) can remove it
        expect(ProjectJoin.exists?(join.id)).to be(true)
        expect(flash[:alert]).to eq("You can only leave a project you joined yourself.")
      end
    end

    it "does not let a member who has their own join remove another member's join" do
      mine = ProjectJoin.create!(project_proposal_id: approved.id, user_id: other.id)
      join = ProjectJoin.create!(project_proposal_id: approved.id, user_id: owner.id)
      content_login!(other)
      expect do
        delete unjoin_project_proposal_project_proposals_path,
               params: { project_proposal_id: approved.id, project_join_id: join.id }
      end.not_to change(ProjectJoin, :count)
      expect(response).to redirect_to(project_proposal_path(approved))
      expect(flash[:alert]).to eq("You can only leave a project you joined yourself.")
      expect(ProjectJoin.where(id: [mine.id, join.id]).count).to eq(2)
    end

    it "does not remove a join through a different proposal's URL" do
      join = ProjectJoin.create!(project_proposal_id: approved.id, user_id: owner.id)
      other_approved = create(:project_proposal, :approved)
      content_login!(owner)
      delete unjoin_project_proposal_project_proposals_path,
          params: { project_proposal_id: other_approved.id, project_join_id: join.id }
      expect(response).to have_http_status(:not_found)
      expect(ProjectJoin.exists?(join.id)).to be(true)
    end

    it "lets users remove their own join, and an admin remove any" do
      join = ProjectJoin.create!(project_proposal_id: approved.id, user_id: owner.id)
      content_login!(owner)
      delete unjoin_project_proposal_project_proposals_path, params: { project_proposal_id: approved.id, project_join_id: join.id }
      expect(ProjectJoin.exists?(join.id)).to be(false)
      expect(flash[:notice]).to eq("You unjoined this project.")
      join = ProjectJoin.create!(project_proposal_id: approved.id, user_id: other.id)
      content_sign_in_as(:admin)
      delete unjoin_project_proposal_project_proposals_path, params: { project_proposal_id: approved.id, project_join_id: join.id }
      expect(ProjectJoin.exists?(join.id)).to be(false)
    end

    it "404s for an unknown join" do
      content_login!(owner)
      delete unjoin_project_proposal_project_proposals_path, params: { project_proposal_id: approved.id, project_join_id: 0 }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "listing pages",
    mutant_expression: [
      "ProjectProposalsController#user_projects",
      "ProjectProposalsController#projects_assigned",
      "ProjectProposalsController#projects_completed",
    ] do
    it "user_projects shows pending / approved / joined sets for the signed-in user" do
      ProjectJoin.create!(project_proposal_id: approved.id, user_id: other.id)
      content_login!(owner)
      get user_projects_project_proposals_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Pending One", "Approved One")
      expect(response.body).not_to include("Declined One")
    end

    it "user_projects titles the page once" do
      content_login!(owner)
      get user_projects_project_proposals_path
      expect(response.body).to include("<title>Project Proposals | MakerRepo</title>")
    end

    it "user_projects sends a guest to the login page" do
      get user_projects_project_proposals_path
      expect(response.location).to start_with("http://www.example.com/login")
    end

    it "projects_assigned lists approved, joined proposals without a repository; projects_completed those with one" do
      joined = create(:project_proposal, :joined, title: "Assigned Only")
      done = create(:project_proposal, :completed, title: "Finished Work")
      get projects_assigned_project_proposals_path
      expect(response.body).to include("Assigned Only")
      expect(response.body).not_to include("Finished Work")
      get projects_completed_project_proposals_path
      expect(response.body).to include("Finished Work")
      expect(response.body).not_to include("Assigned Only")
      expect([joined, done]).to all(be_persisted)
    end
  end

  describe "a proposal whose only repository was deleted",
    mutant_expression: [
      "ProjectProposalsController#projects_assigned",
      "ProjectProposalsController#projects_completed",
    ] do
    it "is listed as assigned again, not as completed" do
      done = create(:project_proposal, :completed, title: "Finished Work")
      hidden = done.repositories.first
      hidden.hide!(by: hidden.owner)
      get projects_assigned_project_proposals_path
      expect(response.body).to include("Finished Work")
      get projects_completed_project_proposals_path
      expect(response.body).not_to include("Finished Work")
    end
  end

  describe "JSON contact details",
    mutant_expression: ["ProjectProposalsController#index", "ProjectProposalsController#show"] do
    let(:public_keys) do
      %w[id user_id admin_id approved title description youtube_link created_at updated_at area url]
    end
    let(:signed_in_keys) { public_keys + %w[client_type] }
    let(:contact_keys) { %w[username email client] }

    it "omits username, email and client for guests and unrelated users" do
      # index.json is not routable in practice: the action only responds to js/html (406).
      get project_proposals_path(format: :json)
      expect(response).to have_http_status(:not_acceptable)

      get project_proposal_path(approved, format: :json)
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body).keys).to match_array(public_keys)

      content_login!(other)
      get project_proposal_path(approved, format: :json)
      expect(JSON.parse(response.body).keys).to match_array(signed_in_keys)
      expect(response.body).not_to include(approved.email, approved.client)
    end

    it "includes them for the owner and for admins" do
      content_login!(owner)
      get project_proposal_path(approved, format: :json)
      body = JSON.parse(response.body)
      expect(body.keys).to match_array(signed_in_keys + contact_keys)
      expect(body.values_at(*contact_keys)).to eq([approved.username, approved.email, approved.client])

      content_sign_in_as(:admin)
      get project_proposal_path(approved, format: :json)
      expect(JSON.parse(response.body).keys).to match_array(signed_in_keys + contact_keys)
    end

    it "leaves the HTML pages unaffected" do
      get project_proposal_path(approved)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Approved One")
      get project_proposals_path
      expect(response).to have_http_status(:ok)
    end
  end

  # Rows of one listing table (the member, assigned and completed pages), by title, top to bottom.
  def listed_titles(scope = "")
    table = Nokogiri::HTML(response.body).at_css("#{scope} table")
    return [] unless table

    title = table.css("thead th").map { |th| th.text.squish }.index("Title")
    table.css("tbody tr").map { |row| row.css("td")[title].text.squish }
  end

  # Proposals created an hour apart, oldest first.
  def proposals_an_hour_apart(prefix, count, **attributes)
    Array.new(count) do |i|
      create(:project_proposal, title: numbered(prefix, i), created_at: (count - i).hours.ago, **attributes)
    end
  end

  # Sixteen proposals, one more than a list page holds.
  def sixteen_proposals(prefix, **attributes) = proposals_an_hour_apart(prefix, 16, **attributes)

  def numbered(prefix, index) = format("%<prefix>s %<index>02d", prefix:, index:)

  def newest_fifteen(prefix) = 15.downto(1).map { |i| numbered(prefix, i) }

  # These lists are viewed by a member, as most visitors see them.
  describe "GET user_projects: what each list holds",
    mutant_expression: "ProjectProposalsController#user_projects" do
    let(:member) { create(:user, :regular_user) }

    it "lists in the joined section only the proposals the viewer joined" do
      mine = create(:project_proposal, :approved, user: other, title: "Joined By Me")
      theirs = create(:project_proposal, :approved, user: member, title: "Joined By Other")
      ProjectJoin.create!(project_proposal_id: mine.id, user_id: member.id)
      ProjectJoin.create!(project_proposal_id: theirs.id, user_id: other.id)
      content_login!(member)

      get user_projects_project_proposals_path

      expect(listed_titles("#proposals_joined")).to eq(["Joined By Me"])
      expect(listed_titles("#proposals_pending")).to eq([])
      expect(listed_titles("#proposals_accepted")).to eq(["Joined By Other"])
    end

    it "shows fifteen proposals per list, newest first, and pages each list by its own parameter" do
      sixteen_proposals("Joined", approved: 1, user: other).each do |proposal|
        ProjectJoin.create!(project_proposal_id: proposal.id, user_id: member.id)
      end
      sixteen_proposals("Waiting", user: member)
      sixteen_proposals("Accepted", approved: 1, user: member)
      content_login!(member)

      get user_projects_project_proposals_path
      expect(listed_titles("#proposals_joined")).to eq(newest_fifteen("Joined"))
      expect(listed_titles("#proposals_pending")).to eq(newest_fifteen("Waiting"))
      expect(listed_titles("#proposals_accepted")).to eq(newest_fifteen("Accepted"))

      get user_projects_project_proposals_path, params: { page_joined: 2 }
      expect(listed_titles("#proposals_joined")).to eq(["Joined 00"])
      expect(listed_titles("#proposals_pending")).to eq(newest_fifteen("Waiting"))

      get user_projects_project_proposals_path, params: { page_pending: 2 }
      expect(listed_titles("#proposals_pending")).to eq(["Waiting 00"])
      expect(listed_titles("#proposals_accepted")).to eq(newest_fifteen("Accepted"))

      get user_projects_project_proposals_path, params: { page_approved: 2 }
      expect(listed_titles("#proposals_accepted")).to eq(["Accepted 00"])
      expect(listed_titles("#proposals_joined")).to eq(newest_fifteen("Joined"))
    end
  end

  # The page links of one section of the member's lists, as [text, href].
  def page_links(scope)
    Nokogiri::HTML(response.body).css("#{scope} .pagination a[href]").map { |a| [a.text.squish, a["href"]] }
  end

  describe "GET user_projects: paging one list",
    mutant_expression: "ProjectProposalsController#user_projects" do
    let(:member) { create(:user, :regular_user) }

    # The list under test with sixteen proposals, the other two with one each.
    def lists_with_sixteen_in(section)
      count = ->(list) { list == section ? 16 : 1 }
      proposals_an_hour_apart("Joined", count["#proposals_joined"], approved: 1, user: other).each do |proposal|
        ProjectJoin.create!(project_proposal_id: proposal.id, user_id: member.id)
      end
      proposals_an_hour_apart("Waiting", count["#proposals_pending"], user: member)
      proposals_an_hour_apart("Accepted", count["#proposals_accepted"], approved: 1, user: member)
    end

    {
      "#proposals_joined" => ["page_joined", "Joined"],
      "#proposals_pending" => ["page_pending", "Waiting"],
      "#proposals_accepted" => ["page_approved", "Accepted"],
    }.each do |section, (key, prefix)|
      it "links #{section} to its second page by #{key}, leaving the other lists on one page" do
        lists_with_sixteen_in(section)
        content_login!(member)

        get user_projects_project_proposals_path

        second = page_links(section).to_h.fetch("2")
        expect(Rack::Utils.parse_query(URI(second).query)).to eq(key => "2")
        (%w[#proposals_joined #proposals_pending #proposals_accepted] - [section]).each do |other_section|
          expect(page_links(other_section)).to eq([])
        end

        get second

        expect(listed_titles(section)).to eq([numbered(prefix, 0)])
      end
    end
  end

  # The column heads of one listing table, left to right.
  def column_heads(scope = "")
    Nokogiri::HTML(response.body).css("#{scope} table thead th").map { |th| th.text.squish }
  end

  describe "GET user_projects: page and sections",
    mutant_expression: "ProjectProposalsController#user_projects" do
    let(:member) { create(:user, :regular_user) }

    it "links each section header to its collapse" do
      content_login!(member)

      get user_projects_project_proposals_path

      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("#proposals_joined")["aria-labelledby"]).to eq("proposals_joined_header")
      expect(doc.at_css("#proposals_joined_header")).to be_present
      expect(doc.at_css("#proposals_pending_header")).to be_present
    end

    it "lists the viewer's pending (no decision) and approved proposals, not declined ones or other members'" do
      create(:project_proposal, user: member, title: "Mine Pending")
      create(:project_proposal, :approved, user: member, title: "Mine Approved")
      create(:project_proposal, :not_approved, user: member, title: "Mine Declined")
      create(:project_proposal, user: other, title: "Theirs Pending")
      create(:project_proposal, :approved, user: other, title: "Theirs Approved")
      content_login!(member)

      get user_projects_project_proposals_path

      expect(listed_titles("#proposals_pending")).to eq(["Mine Pending"])
      expect(listed_titles("#proposals_accepted")).to eq(["Mine Approved"])
    end

    it "shows an admin the Approval column and the Approve and Disapprove buttons only in the pending list" do
      admin = create(:user, :admin)
      create(:project_proposal, user: admin, title: "Admin Pending")
      create(:project_proposal, :approved, user: admin, title: "Admin Approved")
      ProjectJoin.create!(project_proposal_id: pending.id, user_id: admin.id)
      content_login!(admin)

      get user_projects_project_proposals_path

      expect(column_heads("#proposals_pending")).to include("Approval")
      expect(column_heads("#proposals_joined")).not_to include("Approval")
      expect(column_heads("#proposals_accepted")).not_to include("Approval")
      buttons = Nokogiri::HTML(response.body).css("form button").map { |b| b.text.squish }
      expect(buttons.grep(/approve/i)).to eq(%w[Approve Disapprove])
      expect(Nokogiri::HTML(response.body).css("#proposals_pending form button").map { |b| b.text.squish }).to include("Approve", "Disapprove")
    end

    it "shows no Approval column to a member, and none on the assigned and completed lists for an admin" do
      create(:project_proposal, user: member, title: "Mine Pending")
      content_login!(member)
      get user_projects_project_proposals_path
      expect(column_heads("#proposals_pending")).not_to include("Approval")

      create(:project_proposal, :joined, user: other, title: "Assigned Work")
      create(:project_proposal, :completed, user: other, title: "Finished Work")
      content_login!(create(:user, :admin))
      get projects_assigned_project_proposals_path
      expect(column_heads).not_to include("Approval")
      expect(Nokogiri::HTML(response.body).css("form button").map(&:text)).not_to include("Disapprove")
      get projects_completed_project_proposals_path
      expect(column_heads).not_to include("Approval")
      expect(Nokogiri::HTML(response.body).css("form button").map(&:text)).not_to include("Disapprove")
    end
  end

  # The Show links of one listing table, by row title: the path each row's Show link opens, or nil.
  def show_links(scope = "")
    table = Nokogiri::HTML(response.body).at_css("#{scope} table")
    title = table.css("thead th").map { |th| th.text.squish }.index("Title")
    table.css("tbody tr").to_h { |row| [row.css("td")[title].text.squish, show_href(row)] }
  end

  def show_href(row) = row.css("a").find { |a| a.text.squish == "Show" }&.[]("href")

  # A member may open their own proposals and approved ones, so those rows offer a Show link and
  # another member's pending proposal does not.
  describe "the Show link in a member's lists",
    mutant_expression: [
      "ProjectProposalsController#user_projects",
      "ProjectProposalsController#projects_assigned",
      "ProjectProposalsController#projects_completed",
    ] do
    let(:member) { create(:user, :regular_user) }

    it "is offered in the joined list for another member's approved proposal, not their pending one" do
      [approved, pending].each { |proposal| ProjectJoin.create!(project_proposal_id: proposal.id, user_id: member.id) }
      content_login!(member)

      get user_projects_project_proposals_path

      expect(show_links("#proposals_joined"))
        .to eq("Approved One" => project_proposal_path(approved), "Pending One" => nil)
    end

    it "is offered in the pending list for the member's own pending proposal" do
      own = create(:project_proposal, user: member, title: "My Pending Idea")
      content_login!(member)

      get user_projects_project_proposals_path

      expect(show_links("#proposals_pending")).to eq("My Pending Idea" => project_proposal_path(own))
    end

    it "is offered on the assigned and completed lists for another member's approved proposals" do
      assigned = create(:project_proposal, :joined, user: other, title: "Assigned Work")
      done = create(:project_proposal, :completed, user: other, title: "Finished Work")
      content_login!(member)

      get projects_assigned_project_proposals_path
      expect(show_links).to eq("Assigned Work" => project_proposal_path(assigned))

      get projects_completed_project_proposals_path
      expect(show_links).to eq("Finished Work" => project_proposal_path(done))
    end
  end

  describe "GET projects_assigned: what the list holds",
    mutant_expression: "ProjectProposalsController#projects_assigned" do
    before { content_sign_in_as(:regular) }

    it "lists approved, joined proposals once each, fifteen per page, newest first" do
      assigned = sixteen_proposals("Assigned", approved: 1, user: other)
      assigned.each { |proposal| ProjectJoin.create!(project_proposal_id: proposal.id, user_id: other.id) }
      ProjectJoin.create!(project_proposal_id: assigned.last.id, user_id: owner.id)
      ProjectJoin.create!(project_proposal_id: pending.id, user_id: other.id)

      get projects_assigned_project_proposals_path
      expect(listed_titles).to eq(newest_fifteen("Assigned"))
      expect(page_links("").to_h.fetch("2")).to eq(projects_assigned_project_proposals_path(page: 2))

      get projects_assigned_project_proposals_path, params: { page: 2 }
      expect(listed_titles).to eq(["Assigned 00"])
    end
  end

  describe "GET projects_completed: what the list holds",
    mutant_expression: "ProjectProposalsController#projects_completed" do
    before { content_sign_in_as(:regular) }

    it "lists approved proposals with a repository once each, fifteen per page, newest first" do
      completed = sixteen_proposals("Completed", approved: 1, user: other)
      completed.each { |proposal| create(:repository, owner: other, project_proposal_id: proposal.id) }
      create(:repository, owner: other, project_proposal_id: completed.last.id)
      create(:repository, owner: owner, project_proposal_id: pending.id)

      get projects_completed_project_proposals_path
      expect(listed_titles).to eq(newest_fifteen("Completed"))
      expect(page_links("").to_h.fetch("2")).to eq(projects_completed_project_proposals_path(page: 2))

      get projects_completed_project_proposals_path, params: { page: 2 }
      expect(listed_titles).to eq(["Completed 00"])
    end
  end

  describe "GET index: order, pages and filters", mutant_expression: "ProjectProposalsController#index" do
    def listed_rows = Nokogiri::HTML(response.body).css("li > article")

    it "lists the newest proposals first" do
      create(:project_proposal, :approved, title: "Older Idea", created_at: 2.days.ago)
      create(:project_proposal, :approved, title: "Newer Idea", created_at: 1.day.ago)
      get project_proposals_path
      expect(response.body.index("Newer Idea")).to be < response.body.index("Older Idea")
    end

    it "shows twenty proposals a page" do
      create_list(:project_proposal, 21, :approved)
      get project_proposals_path
      expect(listed_rows.size).to eq(20)
      get project_proposals_path, params: { page: 2 }
      expect(listed_rows.size).to eq(2)
    end

    it "shows an admin only the proposals of the semester asked for" do
      approved.update!(season: "fall", year: 2024)
      content_sign_in_as(:admin)
      get project_proposals_path, params: { semester: "fall_2024" }
      expect(response.body).to include("Approved One")
      expect(response.body).not_to include("Pending One", "Declined One")
    end

    it "ignores a semester whose year is not a number" do
      get project_proposals_path, params: { semester: "fall_abc" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Approved One")
    end

    it "answers a script request for the list" do
      get project_proposals_path, xhr: true, headers: { "Accept" => "text/javascript" }
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/javascript")
    end
  end

  describe "GET show: linked repositories and proposals", mutant_expression: "ProjectProposalsController#show" do
    it "orders the linked repositories newest first, or by likes when asked" do
      linked = { owner: owner, project_proposal_id: approved.id }
      create(:repository, title: "Liked Repo", like: 5, created_at: 2.days.ago, **linked)
      create(:repository, title: "Recent Repo", like: 1, created_at: 1.day.ago, **linked)
      get project_proposal_path(approved)
      expect(response.body.index("Recent Repo")).to be < response.body.index("Liked Repo")
      get project_proposal_path(approved, sort: "most_likes")
      expect(response.body.index("Liked Repo")).to be < response.body.index("Recent Repo")
    end

    it "shows nine linked repositories a page" do
      10.times do |i|
        create(:repository, owner: owner, title: format("Bulk Repo %02d", i), created_at: (10 - i).hours.ago,
                            project_proposal_id: approved.id)
      end
      get project_proposal_path(approved)
      expect(response.body).to include("Bulk Repo 01", "Bulk Repo 09")
      expect(response.body).not_to include("Bulk Repo 00")
      get project_proposal_path(approved, page: 2)
      expect(response.body).to include("Bulk Repo 00")
      expect(response.body).not_to include("Bulk Repo 01")
    end

    it "links a revision to the proposal it revises, and the original to none" do
      revision = create(:project_proposal, :approved, linked_project_proposal: approved, title: "Approved Revised")
      get project_proposal_path(revision)
      link = Nokogiri::HTML(response.body).at_css("a:contains('Check out the linked proposition')")
      expect(link["href"]).to eq(project_proposal_path(approved))
      get project_proposal_path(approved)
      expect(response.body).not_to include("Check out the linked proposition")
    end
  end

  describe "join / unjoin: answers and missing ids",
    mutant_expression: [
      "ProjectProposalsController#join_project_proposal",
      "ProjectProposalsController#unjoin_project_proposal",
    ] do
    it "stores the join on the proposal named, says so and returns to it; a second join only alerts" do
      content_login!(other)
      post join_project_proposal_project_proposals_path, params: { project_proposal_id: approved.id }
      expect(response).to redirect_to(project_proposal_path(approved))
      expect(flash[:notice]).to eq("You joined this project.")
      expect(ProjectJoin.where(user_id: other.id).pluck(:project_proposal_id)).to eq([approved.id])
      follow_redirect!

      post join_project_proposal_project_proposals_path, params: { project_proposal_id: approved.id }
      expect(response).to redirect_to(project_proposal_path(approved))
      expect(flash[:notice]).to be_nil
      expect(flash[:alert]).to eq("You already joined this project.")
    end

    it "returns to the proposal after leaving it, and after refusing to remove someone else's join" do
      join = ProjectJoin.create!(project_proposal_id: approved.id, user_id: owner.id)
      unjoin = { project_proposal_id: approved.id, project_join_id: join.id }
      content_login!(other)
      delete unjoin_project_proposal_project_proposals_path, params: unjoin
      expect(response).to redirect_to(project_proposal_path(approved))
      content_login!(owner)
      delete unjoin_project_proposal_project_proposals_path, params: unjoin
      expect(response).to redirect_to(project_proposal_path(approved))
    end

    it "404s when the proposal or the join is not named" do
      join = ProjectJoin.create!(project_proposal_id: approved.id, user_id: owner.id)
      content_login!(owner)
      post join_project_proposal_project_proposals_path
      expect(response).to have_http_status(:not_found)
      delete unjoin_project_proposal_project_proposals_path, params: { project_join_id: join.id }
      expect(response).to have_http_status(:not_found)
      delete unjoin_project_proposal_project_proposals_path, params: { project_proposal_id: approved.id }
      expect(response).to have_http_status(:not_found)
      expect(ProjectJoin.exists?(join.id)).to be(true)
    end
  end

  describe "POST approve / decline: the proposal named",
    mutant_expression: ["ProjectProposalsController#approve", "ProjectProposalsController#decline"] do
    it "declines only the proposal named, records the admin who declined it and returns to the list" do
      admin = content_sign_in_as(:admin)
      reviewer = approved.admin_id
      post decline_project_proposals_path, params: { id: pending.id }
      expect(response).to redirect_to(project_proposals_url)
      expect(pending.reload).to have_attributes(approved: "not_approved", admin_id: admin.id)
      expect(approved.reload).to have_attributes(approved: "approved", admin_id: reviewer)
    end

    it "404s when no proposal is named" do
      content_sign_in_as(:admin)
      post approve_project_proposals_path
      expect(response).to have_http_status(:not_found)
      post decline_project_proposals_path
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST create_revision: a copy that cannot be stored",
    mutant_expression: "ProjectProposalsController#create_revision" do
    it "stores no revision and returns to the original with the reasons" do
      # a legacy row stored before the name was required
      pending.update_columns(username: "") # rubocop:disable Rails/SkipsModelValidations -- a row the validations would refuse
      content_login!(owner)
      expect { post create_revision_project_proposals_path, params: { old_project_proposal_id: pending.id } }
        .not_to change(ProjectProposal, :count)
      expect(response).to redirect_to(project_proposal_path(pending))
      expect(flash[:alert])
        .to eq("The revision was not created. Veuillez entrer votre nom / Please enter your name.")
    end
  end

  describe "refused creates and edits: files named by signed id",
    mutant_expression: ["ProjectProposalsController#create", "ProjectProposalsController#update"] do
    it "shows the form again when a guest fails the captcha with a file named by an unknown signed id" do
      allow(TurnstileHelper).to receive(:verification_enabled?).and_return(true)
      stub_request(:post, TurnstileHelper::TURNSTILE_SITEVERIFY_ENDPOINT)
        .to_return(status: 200, body: { success: false }.to_json)
      post project_proposals_path, params: proposal_params(project_files: ["not-a-signed-id"])
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include('value="New Idea"', "Captcha error, please try again")
    end

    it "shows the form again when an edit with a file named by an unknown signed id has an unreadable photo" do
      content_login!(owner)
      junk = content_named_upload("x.png", content: "junk", type: "image/png")
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Typed Title", project_files: ["not-a-signed-id"] }, images: [junk] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include('value="Typed Title"')
      expect(pending.reload.title).to eq("Pending One")
    end

    it "reads a photo named by the signed id of another proposal's photo, and refuses it when it is not an image" do
      junk = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("junk"), filename: "x.png",
                                                    content_type: "image/png")
      ActiveStorage::Attachment.create!(name: "photos", record: declined, blob: junk)
      content_login!(owner)
      patch project_proposal_path(pending.id),
            params: { project_proposal: { title: "Changed", photos: ["", junk.signed_id] } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(pending.reload.title).to eq("Pending One")
      expect(pending.photos).not_to be_attached
    end

    # The pre-check reads the name as sent ("page0.html ", no known extension, so plain text); the stored
    # name drops the trailing space, so the model reads it as html and refuses each file.
    it "names at most three of the reasons the model gives for refusing files" do
      content_login!(owner)
      files = Array.new(4) { |i| content_named_upload("page#{i}.html ", content: "hello") }
      patch project_proposal_path(pending.id), params: { project_proposal: { title: "Changed" }, files: files }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert])
        .to start_with("The project proposal was not saved. page0.html has a file type that is not allowed")
      expect(flash[:alert].scan("has a file type that is not allowed").size).to eq(3)
      expect(pending.reload.project_files).not_to be_attached
    end
  end
end
