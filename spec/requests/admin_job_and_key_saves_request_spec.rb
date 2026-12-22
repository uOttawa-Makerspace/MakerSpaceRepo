# frozen_string_literal: true

require "rails_helper"

# Saves of the job order settings (types, service groups, services, options) and of keys: where a good save goes, and
# what a refused one leaves.
RSpec.describe "Admin job settings and key saves",
  type: :request,
  mutant_expression: [
    "Admin::JobTypesController*",
    "Admin::JobServiceGroupsController*",
    "Admin::JobServicesController*",
    "Admin::JobOptionsController*",
    "Admin::KeysController*",
  ] do
  let!(:job_type) { create(:job_type, name: "Laser") }
  let!(:group) { create(:job_service_group, job_type: job_type, name: "Acrylic") }
  let(:admin) { create(:user, :admin) }
  let!(:space) { create(:space, name: "Machine Shop", keycode: "MS-1") }

  before { log_in!(admin) }

  describe "a good save" do
    it "creates a job type and returns to the settings page" do
      post admin_job_types_path, params: { job_type: { name: "Mill", service_fee: "3", multiple_files: "true" } }

      expect(response).to redirect_to(settings_job_orders_path)
      expect(flash[:notice]).to eq("The Job Type has been created!")
      expect(JobType.find_by(name: "Mill")).to have_attributes(service_fee: 3, multiple_files: true)
    end

    it "updates a job type in place" do
      patch admin_job_type_path(job_type), params: { job_type: { name: "Laser cutting" } }

      expect(response).to redirect_to(settings_job_orders_path)
      expect(flash[:notice]).to eq("The Job Type has been updated")
      expect(job_type.reload.name).to eq("Laser cutting")
    end

    it "creates a service group" do
      post admin_job_service_groups_path, params: { job_service_group: { name: "Wood", job_type_id: job_type.id } }

      expect(response).to redirect_to(settings_job_orders_path)
      expect(flash[:notice]).to eq("The Service Group has been created!")
      expect(JobServiceGroup.find_by(name: "Wood").job_type).to eq(job_type)
    end

    it "creates a service" do
      post admin_job_services_path,
        params: { job_service: { name: "3mm", unit: "sheet", job_service_group_id: group.id } }

      expect(response).to redirect_to(settings_job_orders_path)
      expect(flash[:notice]).to eq("The Service has been created!")
      expect(JobService.find_by(name: "3mm").job_service_group).to eq(group)
    end

    it "creates an option with its job types" do
      post admin_job_options_path, params: { job_option: { name: "Rush", fee: "4", job_type_ids: ["", job_type.id] } }

      expect(response).to redirect_to(settings_job_orders_path)
      expect(flash[:notice]).to eq("The option has been created!")
      expect(JobOption.find_by(name: "Rush").job_types).to eq([job_type])
    end
  end

  describe "a save the database refuses" do
    it "keeps sending a service of a missing group back to the settings page" do
      expect do
        post admin_job_services_path, params: { job_service: { name: "3mm", unit: "sheet", job_service_group_id: 0 } }
      end.not_to change(JobService, :count)

      expect(response).to redirect_to(settings_job_orders_path)
      expect(flash[:alert]).to start_with("The service was not created.")
    end
  end

  describe "a refused option update" do
    let(:other_type) { create(:job_type, name: "Print") }
    let!(:option) { create(:job_option, name: "Expedited", fee: 5, job_types: [job_type]) }

    before { create(:job_option, name: "Taken") }

    it "writes nothing, job types included" do
      expect do
        patch admin_job_option_path(option), params: { job_option: { name: "Taken", job_type_ids: [other_type.id] } }
      end.not_to(change { [JobOption.count, option.reload.attributes, option.job_type_ids] })
    end

    it "writes nothing when the old option cannot take its copy name" do
      travel_to(Time.zone.local(2026, 11, 17, 10))
      create(:job_option, name: "Expedited (copy #{Time.now.to_i})")

      expect do
        patch admin_job_option_path(option), params: { job_option: { name: "Fresh", job_type_ids: [other_type.id] } }
      end.not_to(change { [JobOption.count, option.reload.attributes, option.job_type_ids] })
    end
  end

  # The page a refused save answers with: the same form, what was typed in it and the list of problems.
  def page_doc
    Nokogiri::HTML(response.body)
  end

  def field(name)
    page_doc.at_css("main form [name='#{name}']:not([type='hidden'])")
  end

  # What each named field of the form holds, by attribute.
  def shown(model, *attributes)
    attributes.to_h do |attribute|
      input = field("#{model}[#{attribute}]")
      [attribute, input.name == "textarea" ? input.text.strip : input["value"].to_s]
    end
  end

  def chosen(name)
    page_doc.css("main form select[name='#{name}'] option[selected]").pluck("value")
  end

  def checked(name)
    page_doc.css("main form input[name='#{name}'][checked]").pluck("value")
  end

  def form_target
    form = page_doc.at_css("main form")
    [form["action"], form.at_css("input[name='_method']")&.[]("value") || "post"]
  end

  def problems
    page_doc.css("#error_explanation li").map(&:text)
  end

  def submit_label
    page_doc.at_css("main form input[type='submit']")["value"]
  end

  def expect_refused_form(target, *messages)
    expect(response).to have_http_status(:unprocessable_content)
    expect(form_target).to eq(target)
    expect(problems).to eq(messages)
    expect(flash.to_h).to be_empty
  end

  describe "a refused job type" do
    let(:typed) do
      { name: "Laser", name_fr: "Découpe", description: "Thin sheets", service_fee: "3.5", multiple_files: "true" }
    end

    def expect_typed_job_type
      expect(shown("job_type", :name, :name_fr, :description, :service_fee))
        .to eq(name: "Laser", name_fr: "Découpe", description: "Thin sheets", service_fee: "3.5")
      expect(checked("job_type[multiple_files]")).to eq(["true"])
    end

    it "shows the new form again with what was typed" do
      expect { post admin_job_types_path, params: { job_type: typed } }.not_to change(JobType, :count)

      expect_refused_form([admin_job_types_path, "post"], "Name has already been taken")
      expect_typed_job_type
      expect(page_doc.at_css("#error_explanation h2").text).to eq("1 error prohibited this job type from being saved:")
    end

    it "shows the edit form again, aimed at the job type" do
      other = create(:job_type, name: "Mill")

      expect { patch admin_job_type_path(other), params: { job_type: typed } }
        .not_to(change { other.reload.attributes })

      expect_refused_form([admin_job_type_path(other), "patch"], "Name has already been taken")
      expect_typed_job_type
      expect(submit_label).to eq("Update Job type")
    end
  end

  describe "a refused service group" do
    let(:typed) do
      { name: "Acrylic", name_fr: "Acrylique", description: "Clear", job_type_id: job_type.id, text_field: "option" }
    end

    def expect_typed_group
      expect(shown("job_service_group", :name, :name_fr, :description))
        .to eq(name: "Acrylic", name_fr: "Acrylique", description: "Clear")
      expect(chosen("job_service_group[job_type_id]")).to eq([job_type.id.to_s])
      expect(checked("job_service_group[text_field]")).to eq(["option"])
    end

    it "shows the new form again with what was typed" do
      expect { post admin_job_service_groups_path, params: { job_service_group: typed } }
        .not_to change(JobServiceGroup, :count)

      expect_refused_form([admin_job_service_groups_path, "post"], "Name has already been taken")
      expect_typed_group
    end

    it "shows the edit form again, aimed at the group" do
      other = create(:job_service_group, job_type: create(:job_type, name: "Mill"), name: "Wood")

      expect { patch admin_job_service_group_path(other), params: { job_service_group: typed } }
        .not_to(change { other.reload.attributes })

      expect_refused_form([admin_job_service_group_path(other), "patch"], "Name has already been taken")
      expect_typed_group
    end
  end

  describe "a refused service" do
    let!(:second_group) { create(:job_service_group, job_type: job_type, name: "Wood") }
    let(:typed) do
      { name: "", name_fr: "Bouleau", description: "Birch", unit: "sheet", internal_price: "2.5",
        external_price: "4", job_service_group_id: second_group.id, required: "true" }
    end

    def expect_typed_service
      expect(shown("job_service", :name, :name_fr, :description, :unit, :internal_price, :external_price))
        .to eq(name: "", name_fr: "Bouleau", description: "Birch", unit: "sheet",
          internal_price: "2.5", external_price: "4")
      expect(chosen("job_service[job_service_group_id]")).to eq([second_group.id.to_s])
      expect(checked("job_service[required]")).to eq(["true"])
    end

    it "shows the new form again with what was typed" do
      expect { post admin_job_services_path, params: { job_service: typed } }.not_to change(JobService, :count)

      expect_refused_form([admin_job_services_path, "post"], "Name This field is required.")
      expect_typed_service
    end

    it "shows the edit form again, aimed at the service being edited, and writes nothing" do
      service = create(:job_service, job_service_group: group, name: "PLA white")

      expect { patch admin_job_service_path(service), params: { job_service: typed } }
        .not_to(change { [JobService.count, service.reload.attributes] })

      expect_refused_form([admin_job_service_path(service), "patch"], "Name This field is required.")
      expect_typed_service
      expect(submit_label).to eq("Update Job service")
    end
  end

  describe "a refused option" do
    let!(:print_type) { create(:job_type, name: "Print") }
    let(:typed) do
      { name: "Taken", name_fr: "Pris", description: "Fast", fee: "7", need_files: "true", is_job_wide: "true",
        job_type_ids: ["", print_type.id] }
    end

    before { create(:job_option, name: "Taken") }

    def expect_typed_option
      expect(shown("job_option", :name, :name_fr, :description, :fee))
        .to eq(name: "Taken", name_fr: "Pris", description: "Fast", fee: "7")
      expect([checked("job_option[need_files]"), checked("job_option[is_job_wide]")]).to eq([["true"], ["true"]])
      expect(chosen("job_option[job_type_ids][]")).to eq([print_type.id.to_s])
    end

    it "shows the new form again with what was typed" do
      expect { post admin_job_options_path, params: { job_option: typed } }.not_to change(JobOption, :count)

      expect_refused_form([admin_job_options_path, "post"], "Name has already been taken")
      expect_typed_option
    end

    it "shows the edit form again, aimed at the option being edited" do
      option = create(:job_option, name: "Expedited", job_types: [job_type])

      expect { patch admin_job_option_path(option), params: { job_option: typed } }
        .not_to(change { [JobOption.count, option.reload.attributes, option.job_type_ids] })

      expect_refused_form([admin_job_option_path(option), "patch"], "Name has already been taken")
      expect_typed_option
      expect(submit_label).to eq("Update Job option")
    end

    it "shows the edit form again when the old option cannot take its copy name" do
      travel_to(Time.zone.local(2026, 11, 17, 10))
      option = create(:job_option, name: "Expedited", job_types: [job_type])
      create(:job_option, name: "Expedited (copy #{Time.now.to_i})")

      patch admin_job_option_path(option), params: { job_option: typed.merge(name: "Fresh") }

      expect_refused_form([admin_job_option_path(option), "patch"], "Name has already been taken")
      expect(field("job_option[name]")["value"]).to eq("Fresh")
      expect(chosen("job_option[job_type_ids][]")).to eq([print_type.id.to_s])
    end

    it "answers in French on a French page" do
      post admin_job_options_path(locale: "fr"), params: { job_option: typed }

      expect(response).to have_http_status(:unprocessable_content)
      expect(page_doc.at_css("#error_explanation h2").text)
        .to eq("1 erreur a empêché l'enregistrement de cette option :")
      expect(problems).to eq(["Nom n'est pas disponible"])
      expect(field("job_option[name_fr]")["value"]).to eq("Pris")
    end
  end

  describe "a refused key" do
    let!(:taken) { create(:key, :regular_key_type, :inventory_status, space: space, number: 11) }
    let(:supervisor) { create(:user, :admin) }
    let(:typed) do
      { key_type: "regular", number: "11", space_id: space.id, status: "lost", supervisor_id: supervisor.id,
        additional_info: "Blue tag" }
    end

    def chosen_key_values
      %w[key_type space_id status supervisor_id].map { |attribute| chosen("key[#{attribute}]") }
    end

    # The notes, and the spaces the space list offers.
    def notes_and_spaces
      [page_doc.at_css("input[name='key[additional_info]']")["value"],
       page_doc.css("select#space-select option").map(&:text)]
    end

    def expect_typed_key
      expect([shown("key", :number), chosen_key_values, notes_and_spaces]).to match(
        [{ number: "11" }, [["regular"], [space.id.to_s], ["lost"], [supervisor.id.to_s]],
         ["Blue tag", include("Machine Shop (MS-1)")]]
      )
    end

    it "shows the new form again with what was typed" do
      expect { post admin_keys_path, params: { key: typed } }.not_to change(Key, :count)

      expect_refused_form([admin_keys_path, "post"], "Number A key already has that number")
      expect_typed_key
    end

    it "shows the keycode, not the space, and hides the notes on a new inventory keycard" do
      post admin_keys_path,
        params: { key: { key_type: "keycard", number: "7", custom_keycode: "", status: "inventory" } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(chosen("key[key_type]")).to eq(["keycard"])
      expect(chosen("key[status]")).to eq(["inventory"])
      expect(page_doc.at_css("#custom-keycode").parent["style"]).to eq("display: block;")
      expect(page_doc.at_css("#space-select").parent["style"]).to eq("display: none;")
      expect(page_doc.at_css("#notes-container")["style"]).to eq("display: none;")
    end

    it "shows the edit form again, aimed at the key" do
      key = create(:key, :regular_key_type, :unknown_status, space: space, number: 12)

      expect { patch admin_key_path(key), params: { key: typed } }.not_to(change { key.reload.attributes })

      expect_refused_form([admin_key_path(key), "patch"], "Number A key already has that number")
      expect_typed_key
    end

    it "answers in French on a French page" do
      post admin_keys_path(locale: "fr"), params: { key: typed }

      expect(response).to have_http_status(:unprocessable_content)
      expect(page_doc.at_css("#error_explanation h2").text).to start_with("1 erreur ")
      expect(problems.size).to eq(1)
      expect(field("key[number]")["value"]).to eq("11")
    end
  end

  describe "the wording of the forms" do
    def label_of(field_id)
      page_doc.at_css("main form label[for='#{field_id}']").text.strip
    end

    def title
      page_doc.at_css("main h1").text
    end

    it "asks for the name of the option, not of a service group" do
      get new_admin_job_option_path
      expect(label_of("job_option_name")).to eq("Name of the Option")

      get new_admin_job_option_path(locale: "fr")
      expect([label_of("job_option_name"), label_of("job_option_name_fr")])
        .to eq(["Nom de l'option", "Nom de l'option en français (facultatif)"])
    end

    it "titles the new service page as a service" do
      get new_admin_job_service_path
      expect(title).to eq("New Service")

      get new_admin_job_service_path(locale: "fr")
      expect(title).to eq("Nouveau service")
    end

    {
      "job_type" => ["Créer le type de commande", "Modifier le type de commande"],
      "job_service_group" => ["Créer le groupe de services", "Modifier le groupe de services"],
      "job_service" => ["Créer le service", "Modifier le service"],
      "job_option" => ["Créer l'option", "Modifier l'option"]
    }.each do |model, (create_label, update_label)|
      it "words the #{model.humanize(capitalize: false)} buttons in French" do
        record = create(model.to_sym)

        get send("new_admin_#{model}_path", locale: "fr")
        expect(submit_label).to eq(create_label)
        get send("edit_admin_#{model}_path", record, locale: "fr")
        expect(submit_label).to eq(update_label)
      end
    end

    it "words the button of a refused option edit in French" do
      create(:job_option, name: "Taken")
      option = create(:job_option, name: "Expedited")

      patch admin_job_option_path(option, locale: "fr"), params: { job_option: { name: "Taken", fee: "1" } }

      expect(submit_label).to eq("Modifier l'option")
    end
  end
end
