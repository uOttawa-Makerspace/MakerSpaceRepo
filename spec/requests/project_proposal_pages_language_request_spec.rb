# frozen_string_literal: true

require "rails_helper"

# The project proposal pages take their wording from the locale files: English keeps its wording, and a member
# who uses the site in French reads French, for every status, role and empty list.
RSpec.describe "Project proposal pages by language", type: :request, mutant_expression: "ProjectProposalsController*" do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user, username: "owner1", name: "Olive Owner") }
  let(:admin) { create(:user, :admin) }

  def proposal(title, *traits, **attrs)
    create(:project_proposal, *traits, 
{ user: owner, title: title, client_interest: "Low / Faible",
      created_at: Time.zone.local(2026, 3, 5, 12) }.merge(attrs))
  end

  let!(:approved) { proposal("Lamp", :approved, season: "winter", year: 2026) }
  let!(:declined) { proposal("Kite", :not_approved) }
  let!(:pending) { proposal("Boat") }

  def main = Nokogiri::HTML(response.body).at_css("main")

  def text(selector = nil) = (selector ? main.css(selector) : [main]).map(&:text).join(" ").squish

  def titles(selector = "[title]") = main.css(selector).filter_map { |node| node["title"] }

  def row(record) = main.css("li article").find { |node| node.at_css("span").text == "##{record.id}" }

  describe "in English" do
    it "labels each proposal in the list with its status, semester and date" do
      content_login!(admin)
      get project_proposals_path

      expect(row(approved).text.squish).to include("Approved", "Winter 2026", "By: owner1", "Client:", "Mar 5, 2026")
      expect(row(declined).text.squish).to include("Not Approved")
      expect(row(pending).text.squish).to include("Pending")
      expect(row(pending).css("[title]").map { |node| node["title"] })
        .to eq(["View proposal", "Approve", "Decline", "Edit proposal", "Delete proposal"])
    end

    it "offers a guest only the view button on a row" do
      get project_proposals_path

      expect(row(approved).css("[title]").map { |node| node["title"] }).to eq(["View proposal"])
      expect(text).to include("Project Proposals", "Search, view, and manage project proposals", "Propose a Project",
                              "Approved Not Approved Pending Decision", "All Semesters", "1 proposals found")
    end

    it "says so when nothing matches" do
      get project_proposals_path, params: { query: "zzzzzz" }

      expect(text).to include("No project proposals match your search or filter criteria.", "Clear Filters")
    end

    it "shows an admin each status on the proposal's page" do
      content_login!(admin)
      { approved => "Validation: Approved", declined => "Validation: Declined", 
pending => "Validation: Not validated" }.each do |record, line|
        get project_proposal_path(record)

        expect(text("#info li")).to include(line)
      end
    end

    it "says which lists of a member are empty" do
      content_login!(create(:user, :regular_user))
      get user_projects_project_proposals_path

      expect(main.css(".accordion-body p").map { |node| node.text.squish }).to eq(["No projects here"] * 3)
    end

    it "lists an admin's columns with the approval of each proposal" do
      create(:project_join, project_proposal: approved, user: owner)
      create(:project_join, project_proposal: declined, user: owner)
      content_login!(admin)
      get projects_assigned_project_proposals_path

      expect(main.css("th").map { |node| node.text.squish }).to eq(
        ["ID #", "User", "Admin", "Client Type", "Client", "Client Interest", "Approved", "Title", "Categories", 
"Proposed on", "Action"]
      )
      expect(main.css("tbody tr td:nth-child(7)").map(&:text)).to eq(["Yes"])
    end
  end

  it "asks a guest to sign in for the client and contact details a member reads" do
    approved.update_columns(client_background: "Deep background", email: "client@example.com")

    { en: ["Sign in to view client info.", "Sign in to view contact information"],
      fr: ["Connectez-vous pour voir l'information sur le client.",
           "Connectez-vous pour voir les coordonnées"] }.each do |locale, lines|
      get project_proposal_path(approved, locale: locale)

      expect(text).to include(*lines)
      expect(main.css("a[href='#{login_path}']").size).to eq(2)
      expect(response.body).not_to include("Deep background", "client@example.com")
    end

    content_login!(create(:user, :regular_user))
    get project_proposal_path(approved, locale: :en)

    expect(text).to include("Deep background")
    expect(main.css("a[href='mailto:client@example.com']")).not_to be_empty
    expect(main.css("a[href='#{login_path}']")).to be_empty
  end

  describe "in French" do
    # Every English wording of these pages, as whole words.
    let(:english_words) do
      [
        "Search", "view", "manage", "Propose", "Projects", "Status", "Semester", "Approved", "Not Approved", "Pending",
        "Decision", "Filters", "proposals", "found", "match", "criteria", "Proposed", "Reviewed", "By:", "Rev of",
        "Winter", "Summer", "Fall", "Organization", "Individual / Individuel", "Low", "Specific", "Supervisor",
        "Sign in",
        "to view", "Not available", "Revisions", "Validation: Approved", "Declined", "validated", "Review", "Tools",
        "Active", "Currently", "Year", "Set", "User", "Admin", "Title", "Action", "Show", "Edit", "Delete",
        "Disapprove",
        "Yes", "Joined", "No projects here", "drag", "drop images", "Invalid", "Previous", "Next", "Saving",
        "Organisation / Organization", "KB"
      ]
    end

    def english_in(string)
      english_words.select { |word| string.match?(/(?<![[:alnum:]])#{Regexp.escape(word)}(?![[:alnum:]])/) }
    end

    # The text of the page plus what a reader is told by its attributes and buttons. Words people typed
    # (titles, descriptions, names) are chosen in these specs so that none is on the list above.
    def shown
      spoken = spoken_attributes
      values = main.css("input[type=submit]").map { |node| node["value"] }
      [text, Nokogiri::HTML(response.body).at_css("title").text, *spoken, *values].join(" | ").squish
    end

    def spoken_attributes
      names = %w[title placeholder aria-label data-confirmation-message-value data-disable-with]
      main.css(names.map { |name| "[#{name}]" }.join(",")).flat_map { |node| names.filter_map { |name| node[name] } }
    end

    def visit(path, params = {})
      get path, params: params.merge(locale: "fr")
      expect(response).to have_http_status(:ok)
      expect(english_in(shown)).to eq([])
      shown
    end

    let!(:full) do
      proposal("Zèbre", :approved, season: "summer", year: 2026, client: "Ville",
               client_type: "Organization / Organisation",
               client_interest: "Low / Faible", project_type: "Spécifique au client / Client Specific",
               description: "Texte", equipments: "Tour", client_background: "Contexte",
               supervisor_background: "Contexte",
               linked_project_proposal: approved, username: "Zoé")
    end

    before do
      full.project_files.attach(io: StringIO.new("%PDF-1.4 " * 300), filename: "plan.pdf", 
content_type: "application/pdf")
      full.photos.attach(io: File.open(Rails.root.join("spec/support/assets/avatar.png")), filename: "avatar.png",
                         content_type: "image/png")
      full.update_columns(project_cost: nil, past_experiences: "Essai|https://example.com")
      create(:project_join, project_proposal: full, user: owner)
      proposal("Girafe", :approved, linked_project_proposal: full)
    end

    %i[guest member other staff admin].each do |role|
      it "shows the list and every proposal they may open to a #{role} in French" do
        viewer = { member: owner, admin: admin, other: create(:user, :regular_user), 
staff: create(:user, :staff) }[role]
        content_login!(viewer) if viewer

        list = visit(project_proposals_path)
        expect(list).to include("Propositions de projet", "Approuvé", "Été 2026", "Tous les semestres", "Par :")
        visible = [approved, declined, pending, full].select do |record|
 record.approved? || %i[member admin].include?(role) end
        visible.each { |record| visit(project_proposal_path(record)) }
        expect(visit(new_project_proposal_path)).to include("ou glissez-déposez des images ici", "Galerie")
      end
    end

    it "labels each status in the list and on the page" do
      content_login!(admin)
      visit(project_proposals_path)

      expect(row(approved).text.squish).to include("Approuvé", "Hiver 2026", "5 mars 2026")
      expect(row(declined).text.squish).to include("Désapprouvé")
      expect(row(pending).text.squish).to include("En attente")
      expect(row(pending).css("[title]").map { |node| node["title"] }).to eq(
        ["Voir la proposition", "Approuver", "Désapprouver", "Modifier la proposition", "Supprimer la proposition"]
      )
      { approved => "Approuvé", declined => "Désapprouvé", pending => "Pas validé" }.each do |record, status|
        visit(project_proposal_path(record))
        expect(text("#info li")).to include("Validation : #{status}")
      end
    end

    it "shows the stored values, the cost, the file size and the semester of a proposal in French" do
      content_login!(admin)
      page = visit(project_proposal_path(full))

      expect(page).to include("Organisation", "Faible", "Spécifique au client", "Non disponible", "2,6 Ko",
                              "Actif présentement pour Été 2026", "Évaluation et outils d'administration",
                              "Révisions de cette proposition")
      expect(full.reload.client_type).to eq("Organization / Organisation")
    end

    it "says how many proposals a filter finds, or that none matches" do
      expect(visit(project_proposals_path, query: "zzzzzz")).to include("Aucune proposition de projet ne correspond")
      expect(visit(project_proposals_path, semester: "winter_2026")).to include("1 proposition trouvée")
      content_login!(admin)
      expect(visit(project_proposals_path, status: %w[0 nil])).to include("2 propositions trouvées")
    end

    it "shows the edit form to its owner and to an admin in French" do
      [owner, admin].each do |viewer|
        content_login!(viewer)
        page = visit(edit_project_proposal_path(full))

        expect(page).to include("Modifier la proposition de projet", "Voir la proposition de projet", 
"Supprimer plan.pdf")
        form = main.at_css("form[data-description-missing]")
        expect(form["data-client-background-missing"]).to eq("Veuillez entrer le contexte du client.")
        expect(form["data-description-missing"]).to eq("Veuillez entrer une description de votre projet.")
        expect(main.at_css("#ignore_past_experiences")["data-link-placeholder"]).to eq("Ajoutez un lien")
        pane = main.at_css("[data-file-upload-proposal-preview]")
        expect([pane["data-file-upload-delete-label"], pane["data-file-upload-drag-label"]])
          .to eq(["Supprimer", "Glisser pour réorganiser"])
      end
    end

    it "shows a member their three lists, filled and empty, in French" do
      content_login!(owner)
      expect(visit(user_projects_project_proposals_path))
        .to include("Propositions auxquelles je participe", "Propositions de projet en attente",
                    "Propositions de projet approuvées")
      content_login!(create(:user, :regular_user))
      visit(user_projects_project_proposals_path)
      expect(main.css(".accordion-body p").map { |node| node.text.squish }).to eq(["Aucun projet ici"] * 3)
    end

    it "shows staff and admins the assigned and completed lists, filled and empty, in French" do
      [create(:user, :staff), admin].each do |viewer|
        content_login!(viewer)
        expect(visit(projects_assigned_project_proposals_path)).to include("Projets assignés", "Zèbre")
        expect(visit(projects_completed_project_proposals_path)).to include("Projets terminés", "Aucun projet ici")
      end
      expect(main.css("th")).to be_empty
      get projects_assigned_project_proposals_path, params: { locale: "fr" }
      expect(main.css("th").map { |node| node.text.squish }).to eq(
        ["N°", "Utilisateur", "Administrateur", "Type de client", "Client", "Intérêt du client", "Approuvé", "Titre",
         "Catégories", "Proposé le", "Actions"]
      )
      expect(main.css("tbody td:nth-child(7)").map(&:text)).to eq(["Oui"])
    end

    it "names every problem of a refused proposal in French and keeps the English wording in English" do
      attributes = { title: "", username: "", email: "", client: "", project_cost: -1 }
      allow_any_instance_of(ProjectProposalsController).to receive(:verify_turnstile).and_return(true)

      post project_proposals_path(locale: "fr"), params: { project_proposal: attributes }
      expect(flash.now[:alert]).to include("Veuillez entrer votre nom.",
                                           "Veuillez entrer le titre du projet.",
                                           "Le coût prévu du projet ne peut pas être inférieur à 0.")
      expect(flash.now[:alert]).not_to include("Please")

      post project_proposals_path(locale: "en"), params: { project_proposal: attributes }
      expect(flash.now[:alert]).to include("Veuillez entrer votre nom / Please enter your name.",
                                           "Coût prévu du projet invalide / Estimated cost can not be below 0")
    end

    def fr_flash(verb, path, params = {})
      public_send(verb, path, params: params.merge(locale: "fr"))
      message = flash[:notice] || flash[:alert]
      follow_redirect! # spends the flash, so the next action shows only its own
      message
    end

    it "answers approving, declining, revising and deleting in French" do
      content_login!(admin)

      expect(fr_flash(:post, approve_project_proposals_path, id: pending.id)).to eq("Proposition de projet approuvée")
      expect(fr_flash(:post, decline_project_proposals_path, 
id: pending.id)).to eq("Proposition de projet désapprouvée")
      expect(fr_flash(:post, create_revision_project_proposals_path, old_project_proposal_id: pending.id))
        .to eq("La révision de la proposition de projet a été créée.")
      expect(fr_flash(:delete, project_proposal_path(pending))).to eq("La proposition de projet a été supprimée.")
      expect(fr_flash(:get, project_proposal_path("999999"))).to eq("Proposition de projet introuvable")
    end

    it "answers joining and leaving in French" do
      member = content_login!(create(:user, :regular_user))
      join = -> { fr_flash(:post, join_project_proposal_project_proposals_path, project_proposal_id: approved.id) }

      expect(join.call).to eq("Vous participez maintenant à ce projet.")
      expect(fr_flash(:post, join_project_proposal_project_proposals_path, project_proposal_id: pending.id))
        .to eq("Vous pouvez seulement vous joindre à une proposition de projet approuvée.")
      others = create(:project_join, project_proposal: approved, user: owner)
      expect(fr_flash(:delete, unjoin_project_proposal_project_proposals_path, project_proposal_id: approved.id,
                                                                               project_join_id: others.id))
        .to eq("Vous pouvez seulement quitter un projet auquel vous vous êtes joint vous-même.")
      mine = ProjectJoin.find_by!(project_proposal: approved, user: member)
      expect(fr_flash(:delete, unjoin_project_proposal_project_proposals_path, project_proposal_id: approved.id,
                                                                               project_join_id: mine.id))
        .to eq("Vous avez quitté ce projet.")
    end

    it "refuses another member's proposal and revision in French" do
      content_login!(create(:user, :regular_user))

      expect(fr_flash(:get, project_proposal_path(pending)))
        .to eq("Vous n'êtes pas autorisé à consulter cette proposition de projet en attente.")
      expect(fr_flash(:get, edit_project_proposal_path(approved)))
        .to eq("Vous n'êtes pas autorisé à modifier cette proposition de projet.")
      expect(fr_flash(:post, create_revision_project_proposals_path, old_project_proposal_id: approved.id))
        .to eq("Vous n'êtes pas autorisé à créer une révision de cette proposition de projet.")
    end

    it "confirms a new proposal, an edit and an edit sent back for review in French" do
      content_login!(owner)
      attributes = { title: "Pont", username: "Zoé", email: "zoe@example.com", client: "Ville", project_cost: 1 }

      expect(fr_flash(:post, project_proposals_path, 
project_proposal: attributes)).to eq("La proposition de projet a été créée.")
      expect(fr_flash(:patch, project_proposal_path(pending), project_proposal: attributes))
        .to eq("La proposition de projet a été modifiée.")
      expect(fr_flash(:patch, project_proposal_path(approved), project_proposal: attributes))
        .to start_with("La proposition de projet a été modifiée. Elle est de nouveau en attente")
    end

    it "names refused files, how many more there are and an unreadable picture in French" do
      content_login!(owner)
      files = 7.times.map do |number|
 content_named_upload("run#{number}.exe", content: "MZ\x90\x00", type: "application/x-msdownload") end

      patch project_proposal_path(pending, locale: "fr"),
            params: { project_proposal: { title: "Pont" }, files: files, 
images: [content_named_upload("x.png", type: "image/png")] }

      expect(flash.now[:alert]).to include(
        "La proposition de projet n'a pas été enregistrée, " \
        "car le type ou la taille de ces fichiers n'est pas permis\u00A0: ",
        "run4.exe et 2 autres.", "Galerie contient au moins un fichier qui ne peut pas être lu comme une image"
      )
    end

    it "asks a guest who proposes too often, or fails the security check, to try again in French" do
      allow_any_instance_of(ProjectProposalsController).to receive(:verify_turnstile).and_return(false)
      counts = Hash.new(0)
      allow(RateLimitCounter).to receive(:increment) { |key, *| counts[key] += 1 } # the test store never counts
      attributes = { title: "Pont" }

      post project_proposals_path(locale: "fr"), params: { project_proposal: attributes }
      expect(flash.now[:alert]).to eq("Erreur de vérification de sécurité. Veuillez réessayer.")
      10.times { post project_proposals_path(locale: "fr"), params: { project_proposal: attributes } }
      expect(flash[:alert]).to eq("Trop de demandes. Veuillez réessayer plus tard.")
    end
  end
end
