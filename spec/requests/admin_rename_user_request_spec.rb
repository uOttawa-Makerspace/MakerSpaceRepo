# frozen_string_literal: true

require "rails_helper"

# An admin renames a member from the Account tab of the member's profile, or from the admin user edit form. The
# member is mailed, in their saved language, that their username changed; a refused rename mails nobody.
RSpec.describe "Admin renames a user", type: :request,
                                       mutant_expression: ["Admin::UsersController#rename_user",
                                                           "Admin::UsersController#update"] do
  include ActiveJob::TestHelper

  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin) }
  let!(:member) do
    create(:user, :regular_user, username: "oldhandle", name: "Ada Member", email: "ada.member@example.com")
  end

  before do
    block_external_http!
    ActionMailer::Base.deliveries.clear
  end

  def login!(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
  end

  def rename(to)
    perform_enqueued_jobs do
      patch rename_user_admin_users_path, params: { id: member.id, rename: to }
    end
  end

  def text_of(mail)
    CGI.unescapeHTML((mail.html_part || mail).body.decoded)
  end

  describe "the Account tab" do
    before { login!(admin) }

    def rename_tab
      Nokogiri::HTML(response.body).at_css("#admin-rename").text.squish
    end

    it "is in English on an English page" do
      get user_path(member.username, locale: "en")

      expect(response).to have_http_status(:ok)
      expect(rename_tab).to include("Send a password reset email to the user associated with this account.",
                                    "Go to reset form", "Rename user to:", "Delete User")
      expect(response.body).to include('value="Update username"')
    end

    it "is in French on a French page" do
      get user_path(member.username, locale: "fr")

      expect(response).to have_http_status(:ok)
      expect(rename_tab).to include("Envoyer un courriel de réinitialisation du mot de passe",
                                    "Aller au formulaire de réinitialisation", "Nouveau nom d'utilisateur :",
                                    "Supprimer l'utilisateur")
      expect(rename_tab).not_to include("Rename user to:", "Delete User")
      expect(response.body).to include('value="Renommer"')
    end

    it "says that a deleted account is hidden, keeps what the person did and can be restored" do
      said = %w[en fr].map do |locale|
        get user_path(member.username, locale: locale)
        rename_tab
      end

      expect(said.first).to include("Deleting an account hides it. Nothing the person did is deleted.", "can restore")
      expect(said.last).to include("Rien de ce que la personne a fait n'est supprimé.", "peut restaurer le compte")
    end
  end

  describe "the mail to the member" do
    before { login!(admin) }

    it "tells the member once, with the old and the new username and a link to the new profile" do
      rename("newhandle")

      expect(response).to redirect_to(user_path("newhandle"))
      expect(member.reload.username).to eq("newhandle")
      mail = ActionMailer::Base.deliveries.sole
      expect(mail.to).to eq(["ada.member@example.com"])
      expect(mail.subject).to eq("MakerRepo | Your username has changed")
      body = text_of(mail)
      expect(body).to include("Hello Ada Member,")
      expect(body).to include("Your username was changed from <b>oldhandle</b> to <b>newhandle</b> by a MakerRepo " \
                              "administrator.")
      expect(body).to match(%r{<a href="https?://[^/"]+/newhandle">})
    end

    it "is written in the member's saved language" do
      member.update!(locale: "fr")
      rename("nouveaunom")

      mail = ActionMailer::Base.deliveries.sole
      expect(mail.subject).to eq("MakerRepo | Votre nom d'utilisateur a changé")
      expect(text_of(mail)).to include("Bonjour Ada Member,",
                                       "Votre nom d'utilisateur <b>oldhandle</b> a été remplacé par <b>nouveaunom</b>")
    end

    {
      "taken" => -> { create(:user, :regular_user, username: "takenname").username },
      "reserved" => -> { "admin" },
      "invalid" => -> { "bad name!" }
    }.each do |reason, name|
      it "is not sent when the new username is #{reason}" do
        rename(instance_exec(&name))

        expect(flash[:alert]).to start_with("Username invalid:")
        expect(member.reload.username).to eq("oldhandle")
        expect(ActionMailer::Base.deliveries).to be_empty
      end
    end

    it "is not sent when no username is given" do
      rename("")

      expect(flash[:alert]).to eq("No username provided")
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "is not sent when the username given is the current one, and the notice says nothing changed" do
      rename("oldhandle")

      expect(response).to redirect_to(user_path("oldhandle"))
      expect(flash[:notice]).to eq("The username is unchanged.")
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "is sent for a change of letter case only" do
      rename("OldHandle")

      expect(flash[:notice]).to eq("User renamed successfully")
      expect(member.reload.username).to eq("OldHandle")
      expect(text_of(ActionMailer::Base.deliveries.sole)).to include("from <b>oldhandle</b> to <b>OldHandle</b>")
    end
  end

  describe "the admin user edit form" do
    before { login!(admin) }

    def edit(user_params)
      perform_enqueued_jobs do
        form = { name: "Ada Member", username: "oldhandle" }.merge(user_params)
        patch admin_user_path(member), params: { user: form }
      end
    end

    it "mails the member once, in their saved language, when the username changed" do
      member.update!(locale: "fr")
      edit(username: "nouveaunom")

      expect(response).to redirect_to(edit_admin_user_path(member))
      expect(member.reload.username).to eq("nouveaunom")
      mail = ActionMailer::Base.deliveries.sole
      expect(mail.to).to eq(["ada.member@example.com"])
      expect(mail.subject).to eq("MakerRepo | Votre nom d'utilisateur a changé")
      expect(text_of(mail)).to include("<b>oldhandle</b> a été remplacé par <b>nouveaunom</b>")
    end

    it "mails nobody when the username is unchanged" do
      edit(name: "Ada Renamed")

      expect(response).to redirect_to(edit_admin_user_path(member))
      expect(member.reload.name).to eq("Ada Renamed")
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "mails nobody when the save is refused" do
      edit(username: "nouveaunom", gender: "Bogus")

      expect(response).to have_http_status(:unprocessable_content)
      expect(member.reload.username).to eq("oldhandle")
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "mails nobody when the RFID card is refused" do
      taken = Rfid.create!(card_number: "taken#{SecureRandom.hex(3)}", user: create(:user, :regular_user))
      edit(username: "nouveaunom", rfid: taken.id)

      expect(response).to have_http_status(:unprocessable_content)
      expect(member.reload.username).to eq("oldhandle")
      expect(ActionMailer::Base.deliveries).to be_empty
    end
  end

  { "a staff member" => :staff, "a member" => :regular_user }.each do |who, role|
    it "refuses #{who}, renames nothing and mails nobody" do
      login!(create(:user, role))
      rename("newhandle")

      expect(response).to redirect_to(root_path)
      expect(member.reload.username).to eq("oldhandle")
      expect(ActionMailer::Base.deliveries).to be_empty
    end
  end
end
