# frozen_string_literal: true

require "rails_helper"

# Characterization spec for Admin::ContactInfosController (chunk 9 "Identity"):
# admin-only CRUD, with the odd name-from-space_id behavior on create.

RSpec.describe "Admin::ContactInfos (HTTP contract)",
  type: :request,
  mutant_expression: "Admin::ContactInfosController*" do
  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin) }
  let(:staff) { create(:user, :staff) }
  let(:regular) { create(:user, :regular_user) }
  let!(:info) { create(:contact_info, name: "Front Desk") }

  before { block_external_http! }

  def login!(u)
    post login_authentication_path, params: { username_email: u.username, password: password }
  end

  def valid_params(extra = {})
    { contact_info: { space_id: "Custom Label", email: "x@example.com", address: "1 Main",
                      phone_number: "555", url: "http://x.test", show_hours: "0" }.merge(extra) }
  end

  describe "authorization: non-admins are bounced to /" do
    { guest: nil, regular: :regular, staff: :staff }.each do |role, who|
      context "as #{role}" do
        before { login!(send(who)) if who }

        it "refuses every action and changes nothing" do
          get admin_contact_infos_path
          expect_admin_area_bounce(guest: who.nil?)
          get new_admin_contact_info_path
          expect_admin_area_bounce(guest: who.nil?)
          get edit_admin_contact_info_path(info)
          expect_admin_area_bounce(guest: who.nil?)
          expect { post admin_contact_infos_path, params: valid_params }.not_to change(ContactInfo, :count)
          expect_admin_area_bounce(guest: who.nil?)
          patch admin_contact_info_path(info), params: { contact_info: { name: "Hacked" } }
          expect_admin_area_bounce(guest: who.nil?)
          expect(info.reload.name).to eq("Front Desk")
          expect { delete admin_contact_info_path(info) }.not_to change(ContactInfo, :count)
          expect_admin_area_bounce(guest: who.nil?)
        end
      end
    end
  end

  describe "as admin" do
    before { login!(admin) }

    it "index lists contacts ordered by name" do
      create(:contact_info, name: "Aardvark Office")
      get admin_contact_infos_path
      expect(response).to have_http_status(:ok)
      expect(response.body.index("Aardvark Office")).to be < response.body.index("Front Desk")
    end

    it "refuses an opening-hours day state outside the list with a message and changes nothing" do
      hours = create(:opening_hour, contact_info: info)
      patch admin_contact_info_path(info), params: { contact_info: { opening_hours_attributes: [
        { id: hours.id, target_en: "Staff", target_fr: "Personnel", sunday_closed_all_day: "bogus" }
      ] } }
      expect(response).to have_http_status(:unprocessable_content)
      errors = Nokogiri::HTML5(response.body).css("#error_explanation li").map(&:text)
      expect(errors.join).to include("Selection is not valid.")
      expect(hours.reload).to have_attributes(target_en: nil, target_fr: nil, sunday_closed_all_day: "open")
    end

    it "new renders" do
      get new_admin_contact_info_path
      expect(response).to have_http_status(:ok)
    end

    it "edit renders" do
      get edit_admin_contact_info_path(info)
      expect(response).to have_http_status(:ok)
    end

    it "has no show route: 404" do
      get "/admin/contact_infos/#{info.id}"
      expect(response).to have_http_status(:not_found)
    end

    it "create with a non-space value uses it as the name and nils space_id" do
      expect { post admin_contact_infos_path, params: valid_params }.to change(ContactInfo, :count).by(1)
      expect(response).to redirect_to(admin_contact_infos_path)
      expect(flash[:notice]).to eq("You've successfully created a new Contact Info !")
      created = ContactInfo.order(:id).last
      expect(created.name).to eq("Custom Label")
      expect(created.space_id).to be_nil
      expect(created.email).to eq("x@example.com")
    end

    it "create with a real space id copies the space name" do
      space = create(:space)
      post admin_contact_infos_path, params: valid_params(space_id: space.id.to_s)
      created = ContactInfo.order(:id).last
      expect(created.name).to eq(space.name)
      expect(created.space_id).to eq(space.id)
    end

    it "create saves nested opening hours (rejecting rows without target_en/target_fr)" do
      post admin_contact_infos_path,
           params: valid_params(opening_hours_attributes: {
                                  "0" => { target_en: "Week", target_fr: "Semaine", monday_opening: "09:00" },
                                  "1" => { target_en: "", target_fr: "" }
                                })
      expect(ContactInfo.order(:id).last.opening_hours.count).to eq(1)
    end

    it "create without the contact_info param redirects with the missing-parameter alert and creates nothing" do
      expect { post admin_contact_infos_path, params: {} }.not_to change(ContactInfo, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to include("contact_info")
    end

    it "create with a non-hash contact_info param answers like a missing one and creates nothing" do
      expect { post admin_contact_infos_path, params: { contact_info: "x" } }.not_to change(ContactInfo, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to include("contact_info")
    end

    it "update with a non-hash contact_info param answers like a missing one and changes nothing" do
      patch admin_contact_info_path(info), params: { contact_info: "x" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to include("contact_info")
      expect(info.reload.name).to eq("Front Desk")
    end

    context "when the record cannot be saved" do
      before do
        allow_any_instance_of(ContactInfo).to receive(:save) do |record|
          record.errors.add(:email, "is invalid")
          false
        end
      end

      it "create re-renders the form with the errors and creates nothing" do
        expect { post admin_contact_infos_path, params: valid_params }.not_to change(ContactInfo, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Create a new Contact Info")
        expect(response.body).to include("Email is invalid")
        expect(response.body).to include("1 error prevented this contact info from being saved:")
      end

      it "create shows the error heading in French" do
        post admin_contact_infos_path, params: valid_params.merge(locale: "fr")
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(CGI.escapeHTML("1 erreur a empêché l'enregistrement de cette fiche de contact"))
      end
    end

    it "update changes fields and redirects with notice" do
      patch admin_contact_info_path(info), params: { contact_info: { name: "Renamed", phone_number: "123" } }
      expect(response).to redirect_to(admin_contact_infos_path)
      expect(flash[:notice]).to eq("Contact Info updated")
      expect(info.reload.name).to eq("Renamed")
      expect(info.phone_number).to eq("123")
    end

    it "update can add and destroy nested opening hours" do
      patch admin_contact_info_path(info),
            params: { contact_info: { opening_hours_attributes: { "0" => { target_en: "A", target_fr: "B" } } } }
      oh = info.opening_hours.reload.first
      expect(oh).to be_present
      patch admin_contact_info_path(info),
            params: { contact_info: { opening_hours_attributes: { "0" => { id: oh.id, _destroy: "1" } } } }
      expect(info.opening_hours.reload).to be_empty
    end

    it "destroy removes the contact and its opening hours" do
      info.opening_hours.create!(target_en: "A", target_fr: "B")
      expect { delete admin_contact_info_path(info) }.to change(ContactInfo, :count).by(-1)
      expect(response).to redirect_to(admin_contact_infos_path)
      expect(flash[:notice]).to eq("Contact Info Deleted")
      expect(OpeningHour.where(contact_info_id: info.id)).to be_empty
    end

    it "unknown id: 404" do
      get edit_admin_contact_info_path(0)
      expect(response).to have_http_status(:not_found)
    end

    it "saves a contact with a blank name and email" do
      expect { post admin_contact_infos_path, params: valid_params(space_id: "", email: "") }
        .to change(ContactInfo, :count).by(1)
      expect(ContactInfo.order(:id).last.name).to eq("")
    end
  end

  describe "the space box" do
    before { login!(admin) }

    let(:space) { create(:space, name: "Alpha Lab") }
    let(:other_space) { create(:space, name: "Zulu Lab") }
    let(:stored) { create(:contact_info, name: "Front Counter", space_id: space.id) }

    # A label that starts with the number of a space.
    let(:numbered_label) { "#{space.id}D print desk" }

    def edit_and_send(contact, values = {})
      get edit_admin_contact_info_path(contact)
      submit_rendered_form("form[id^=edit_contact_info]", values)
    end

    def stored_choice(contact)
      contact.reload.values_at(:name, :space_id)
    end

    it "takes a new label that starts with a space's number as a label" do
      post admin_contact_infos_path, params: valid_params(space_id: numbered_label)

      expect(ContactInfo.order(:id).last).to have_attributes(name: numbered_label, space_id: nil)
    end

    it "saves a label typed on the edit page as the name, with no space" do
      edit_and_send(stored, "contact_info[space_id]" => "Pop-up desk", "contact_info[phone_number]" => "555-0199")

      expect(response).to redirect_to(admin_contact_infos_path)
      expect(flash[:notice]).to eq("Contact Info updated")
      expect(stored_choice(stored)).to eq(["Pop-up desk", nil])
      expect(stored.phone_number).to eq("555-0199")
    end

    it "takes an edit's label that starts with a space's number as a label" do
      edit_and_send(stored, "contact_info[space_id]" => numbered_label)

      expect(stored_choice(stored)).to eq([numbered_label, nil])
    end

    def error_messages
      Nokogiri::HTML5(response.body).css("#error_explanation li").map(&:text)
    end

    def typed(name)
      Nokogiri::HTML5(response.body).at_css("input[name='#{name}']")["value"]
    end

    let(:space_gone) { "The chosen space no longer exists. Choose another one." }

    it "refuses a number that is no space's, and keeps the name and space" do
      edit_and_send(stored, "contact_info[space_id]" => "999999999999999999999")

      expect(response).to have_http_status(:unprocessable_content)
      expect(error_messages).to eq([space_gone])
      expect(stored_choice(stored)).to eq(["Front Counter", space.id])
    end

    { "en" => "The chosen space no longer exists. Choose another one.",
      "fr" => "L'espace choisi n'existe plus. Choisissez-en un autre." }.each do |locale, message|
      it "refuses a space deleted since the edit page was opened, in #{locale}" do
        chosen = other_space.id.to_s
        get edit_admin_contact_info_path(stored, locale: locale)
        other_space.destroy!
        submit_rendered_form("form[id^=edit_contact_info]", "contact_info[space_id]" => chosen,
                                                            "contact_info[phone_number]" => "555-0199")

        expect(response).to have_http_status(:unprocessable_content)
        expect(error_messages).to eq([message])
        expect(typed("contact_info[phone_number]")).to eq("555-0199")
        expect(stored_choice(stored)).to eq(["Front Counter", space.id])
      end
    end

    it "keeps the stored space when the form refused for a deleted one is sent again without choosing" do
      chosen = other_space.id.to_s
      get edit_admin_contact_info_path(stored)
      other_space.destroy!
      submit_rendered_form("form[id^=edit_contact_info]", "contact_info[space_id]" => chosen,
                                                          "contact_info[phone_number]" => "555-0199")
      expect(response).to have_http_status(:unprocessable_content)

      submit_rendered_form("form[id^=edit_contact_info]", "contact_info[phone_number]" => "555-0142")

      expect(response).to have_http_status(:found)
      expect(stored_choice(stored)).to eq(["Front Counter", space.id])
      expect(stored.reload.phone_number).to eq("555-0142")
    end

    it "refuses a space deleted since the new page was opened, and leaves the box empty" do
      chosen = other_space.id.to_s
      get new_admin_contact_info_path
      other_space.destroy!

      expect do
        submit_rendered_form("form[id^=new_contact_info]", "contact_info[space_id]" => chosen,
                                                           "contact_info[email]" => "x@example.com")
      end.not_to change(ContactInfo, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(error_messages).to eq([space_gone])
      expect(typed("contact_info[email]")).to eq("x@example.com")
      form = RenderedForm::Form.all(Nokogiri::HTML5(response.body)).find { it.node.matches?("form[id^=new_contact_info]") }
      expect(form.pairs.filter_map { |name, value| value if name == "contact_info[space_id]" }).to eq([""])
    end

    it "keeps the typed name over a label typed beside it" do
      edit_and_send(stored, "contact_info[space_id]" => "Pop-up desk", "contact_info[name]" => "Main Counter")

      expect(stored_choice(stored)).to eq(["Main Counter", nil])
    end

    it "names the contact by the label when the name field was emptied" do
      edit_and_send(stored, "contact_info[space_id]" => "Pop-up desk", "contact_info[name]" => "")

      expect(stored_choice(stored)).to eq(["Pop-up desk", nil])
    end

    it "keeps the stored name and space when the box is left alone" do
      expect { edit_and_send(stored, "contact_info[phone_number]" => "555-0199") }
        .not_to(change { stored_choice(stored) })
      expect(response).to redirect_to(admin_contact_infos_path)
    end

    it "keeps the name of a contact with no space when the box is left empty" do
      loose = create(:contact_info, name: "Pop-up desk")

      expect { edit_and_send(loose, "contact_info[phone_number]" => "555-0199") }
        .not_to(change { stored_choice(loose) })
      expect(response).to redirect_to(admin_contact_infos_path)
    end

    it "changes the space and keeps the name when another space is chosen" do
      edit_and_send(stored, "contact_info[space_id]" => other_space.id.to_s)

      expect(stored_choice(stored)).to eq(["Front Counter", other_space.id])
    end

    it "clears the space and keeps the name when the box is cleared" do
      edit_and_send(stored, "contact_info[space_id]" => "")

      expect(stored_choice(stored)).to eq(["Front Counter", nil])
    end

    it "keeps the space when an update does not send the box" do
      patch admin_contact_info_path(stored), params: { contact_info: { phone_number: "555-0199" } }

      expect(stored_choice(stored)).to eq(["Front Counter", space.id])
    end

    it "keeps a typed label in the name field of a refused edit, and saves it when sent again" do
      edit_and_send(stored, "contact_info[space_id]" => "Pop-up desk",
                            "contact_info[opening_hours_attributes][0][notes_en]" => "Ring")

      expect(response).to have_http_status(:unprocessable_content)
      expect(Nokogiri::HTML5(response.body).at_css("input#contact_info_name")["value"]).to eq("Pop-up desk")
      expect(stored_choice(stored)).to eq(["Front Counter", space.id])

      submit_rendered_form("form[id^=edit_contact_info]",
                           "contact_info[opening_hours_attributes][0][target_en]" => "Desk")
      expect(stored_choice(stored)).to eq(["Pop-up desk", nil])
    end

    it "names the box \"Associated Space\" and labels the web address once on the edit page" do
      get edit_admin_contact_info_path(stored)
      page = Nokogiri::HTML5(response.body)

      expect(page.at_css("label#contact_info_space_label").text).to eq("Associated Space")
      expect(page.css("label[for=contact_info_url]").size).to eq(1)
    end
  end

  describe "space dropdown order" do
    before do
      login!(admin)
      @zulu = create(:space, name: "Zulu Lab")
      @alpha = create(:space, name: "Alpha Lab")
    end

    def option_pairs(path, field = "select#contact_info_space_id")
      get path
      Nokogiri::HTML(response.body).css("#{field} option").map { [it.text, it["value"].to_i] }
    end

    it "lists the spaces by name on the new form" do
      pairs = option_pairs(new_admin_contact_info_path)
      expect(pairs).to eq(Space.order(:name).pluck(:name, :id))
      expect(pairs.index(["Alpha Lab", @alpha.id])).to be < pairs.index(["Zulu Lab", @zulu.id])
    end

    it "lists the spaces by name on the edit form, with the saved space selected" do
      info.update!(space_id: @zulu.id)
      # A required select starts with a blank prompt option.
      pairs = option_pairs(edit_admin_contact_info_path(info))
      expect(pairs.first).to eq(["", 0])
      pairs.shift
      expect(pairs).to eq(Space.order(:name).pluck(:name, :id))
      selected = Nokogiri::HTML(response.body).css("select#contact_info_space_id option[selected]")
      expect(selected.map { it["value"].to_i }).to eq([@zulu.id])
    end

    it "marks no space as selected on the edit form when the contact has none" do
      info.update!(space_id: nil)
      get edit_admin_contact_info_path(info)
      expect(Nokogiri::HTML(response.body).css("select#contact_info_space_id option[selected]")).to be_empty
    end

    it "keeps the full ordered list and the chosen space when a failed create re-renders the new form" do
      allow_any_instance_of(ContactInfo).to receive(:save) { |record| record.errors.add(:email, "is invalid") && false }
      post admin_contact_infos_path, params: valid_params(space_id: @zulu.id.to_s)
      doc = Nokogiri::HTML(response.body)
      pairs = doc.css("select#contact_info_space_id option").map { [it.text, it["value"].to_i] }
      expect(pairs).to eq(Space.order(:name).pluck(:name, :id))
      expect(doc.css("select#contact_info_space_id option[selected]").map { it["value"].to_i }).to eq([@zulu.id])
    end

    def field(name)
      "contact_info[opening_hours_attributes][0][#{name}]"
    end

    def submit_new_form(values)
      submit_rendered_form("form[id^=new_contact_info]", values)
    end

    # A footer without a header is refused.
    def refused_create(values)
      get new_admin_contact_info_path
      typed = { field(:notes_en) => "Closed on holidays", "contact_info[email]" => "x@example.com" }
      submit_new_form(typed.merge(values))
      expect(response).to have_http_status(:unprocessable_content)
    end

    def sent_again(name)
      forms = RenderedForm::Form.all(Nokogiri::HTML5(response.body))
      form = forms.find { it.node.matches?("form[id^=new_contact_info]") }
      form.pairs.filter_map { |pair_name, value| value if pair_name == name }
    end

    it "shows hours as ticked on the untouched new form" do
      get new_admin_contact_info_path
      expect(Nokogiri::HTML5(response.body).at_css("input#contact_info_show_hours")["checked"]).to eq("checked")
    end

    it "keeps the chosen space and the unticked hours of a refused create, and saves them when sent again" do
      expect { refused_create("contact_info[space_id]" => @zulu.id.to_s, "contact_info[show_hours]" => "0") }
        .not_to change(ContactInfo, :count)
      expect([sent_again("contact_info[space_id]"), sent_again("contact_info[show_hours]")])
        .to eq([[@zulu.id.to_s], ["0"]])

      expect { submit_new_form(field(:target_en) => "Weekdays") }.to change(ContactInfo, :count).by(1)
      expect(ContactInfo.order(:id).last).to have_attributes(space_id: @zulu.id, name: "Zulu Lab", show_hours: false)
    end

    it "keeps a typed label through a refused create, and saves it when sent again" do
      expect { refused_create("contact_info[space_id]" => "Pop-up desk") }.not_to change(ContactInfo, :count)
      expect(sent_again("contact_info[space_id]")).to eq(["Pop-up desk"])

      expect { submit_new_form(field(:target_en) => "Weekdays") }.to change(ContactInfo, :count).by(1)
      expect(ContactInfo.order(:id).last).to have_attributes(space_id: nil, name: "Pop-up desk", show_hours: true)
    end

    it "keeps a cleared space cleared through a refused create, instead of choosing the first one" do
      refused_create("contact_info[space_id]" => "")
      expect(sent_again("contact_info[space_id]")).to eq([""])
    end

    it "names the missing header as the form's own labels do" do
      { "en" => "table header", "fr" => "en-tête" }.each do |locale, words|
        get new_admin_contact_info_path(locale: locale)
        labels = Nokogiri::HTML5(response.body).css("label[for*=_target_]").map { it.text.downcase }
        expect(labels.size).to eq(2)
        expect(labels).to all(include(words))
        expect(I18n.t("activerecord.errors.models.opening_hour.attributes.base.header_missing", locale: locale))
          .to include(words)
      end
    end
  end
end
