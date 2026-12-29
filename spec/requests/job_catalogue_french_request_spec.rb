# frozen_string_literal: true

require "rails_helper"

# The job order catalogue (job types, service groups, admin-made services and options) shows its
# French names and texts on French pages and its English ones otherwise; a blank French value shows
# the English one. The staff order list keeps the English job type names (its filter matches them),
# the "Design Services" check reads the English name, and the admin forms save both languages.
RSpec.describe "Job order catalogue in English and French",
  type: :request,
  mutant_expression: [
    "JobTasksController*",
    "JobOrdersController*",
    "Admin::JobTypesController*",
    "Admin::JobServiceGroupsController*",
    "Admin::JobServicesController*",
    "Admin::JobOptionsController*",
  ] do
  let(:owner) { create(:user, :regular_user) }
  let(:fr) { { locale: "fr" } }
  let(:job_type) { JobType.find_by!(name: "3D Print") }
  let(:group) { create(:job_service_group, name: "Materials", description: "What to print with", job_type: job_type) }
  let(:service) do
    create(:job_service, name: "PLA", description: "Plain plastic", unit: "g", external_price: 15.5,
      job_service_group: group)
  end
  let(:option) { create(:job_option, name: "Polish", description: "<i>Smooth finish</i>", fee: 5) }
  let(:order) { make_job_order!(owner: owner) }
  let(:task) { order.job_tasks.create!(title: "Print A", job_type: job_type, job_service: service) }

  def french_texts = {
    job_type: { name_fr: "Impression 3D", description_fr: "Imprimer un fichier",
                comments_fr: "<b>Apportez votre filament</b>" },
    group: { name_fr: "Matériaux", description_fr: "Avec quoi imprimer" },
    service: { name_fr: "Plastique PLA", description_fr: "Plastique simple" },
    option: { name_fr: "Polissage", description_fr: "<i>Fini lisse</i>" }
  }

  before do
    stub_shopify_admin!
    seed_job_statuses!
    seed_job_types!
    job_type.update!(description: "Print a file", comments: "<b>Bring your own filament</b>",
                     file_description: "Upload an STL file")
    job_type.job_options << option
  end

  def page_text = Nokogiri::HTML(response.body).text.squish

  def copied_on_edit?(record) = record.is_a?(CopiesOnEdit)

  def translate!(blank: false)
    { job_type: job_type, group: group, service: service, option: option }.each do |key, record|
      texts = french_texts.fetch(key).transform_values { |value| blank ? " " : value }
      # a service or option edited through update is copied: the new row gets the text, the order's task keeps the old one
      copied_on_edit?(record) ? record.update_columns(texts) : record.update!(texts) # rubocop:disable Rails/SkipsModelValidations -- in place, as CopiesOnEdit rows are copied by update!
    end
  end

  def choose_option!
    task.job_task_options.create!(job_option: option)
  end

  def quote!
    choose_option!
    task.build_job_task_quote(price: 20, service_price: 3, service_quantity: 4).save!
    task.job_task_quote.job_task_quote_options.create!(job_option: option, price: 7.25)
    order.reload
  end

  def english_wizard = [
    "3D Print", "Print a file", "Materials", "What to print with", "PLA ($15.5/g)", "Plain plastic",
    "Bring your own filament", "Upload an STL file", "Polish ($5.00)", "Smooth finish"
  ]

  def french_wizard = [
    "Impression 3D", "Imprimer un fichier", "Matériaux", "Avec quoi imprimer", "Plastique PLA (15,5 $/g)",
    "Plastique simple", "Apportez votre filament", "Upload an STL file", "Polissage (5,00 $)", "Fini lisse"
  ]

  def wizard_text(params = {})
    [1, 2, 3].map do |step|
      get edit_job_order_job_task_path(order, task, step: step), params: params
      expect(response).to have_http_status(:ok)
      page_text
    end.join(" ")
  end

  describe "customer wizard", mutant_expression: "JobTasksController#edit" do
    before { session_login!(owner) }

    it "shows the English catalogue on English pages" do
      expect(wizard_text).to include(*english_wizard)
    end

    it "shows the English catalogue on French pages when there is no French text" do
      expect(wizard_text(fr)).to include("3D Print", "Print a file", "Materials", "What to print with",
                                         "PLA (15,5 $/g)", "Plain plastic", "Bring your own filament",
                                         "Upload an STL file", "Polish (5,00 $)", "Smooth finish")
    end

    it "shows the French catalogue on French pages, and the English one on English pages" do
      translate!

      text = wizard_text(fr)
      expect(text).to include(*french_wizard)
      expect(text).not_to include("Print a file", "Materials", "Plain plastic", "Bring your own filament", "Polish (")

      expect(wizard_text(locale: "en")).to include(*english_wizard)
    end

    it "shows the English catalogue on French pages when the French text is blank" do
      translate!(blank: true)

      expect(wizard_text(fr)).to include("3D Print", "Print a file", "Materials", "PLA (15,5 $/g)", "Polish (5,00 $)")
    end

    it "keeps the design request step and the job type list working with a French Design Services name" do
      JobType.design_services.update!(name_fr: "Services de conception")
      design = order.job_tasks.create!(title: "Design", job_type: JobType.design_services)

      get edit_job_order_job_task_path(order, design, step: 2), params: fr
      expect(page_text).to include("Créer une commande")

      get edit_job_order_job_task_path(order, task, step: 1), params: fr
      names = Nokogiri::HTML(response.body).css("#job_type_select option").map(&:text)
      expect(names).not_to include("Services de conception", "Design Services")
    end
  end

  describe "order pages",
    mutant_expression: [
      "JobOrdersController#show",
      "JobOrdersController#index",
      "JobOrdersController#invoice",
    ] do
    let(:order) { make_job_order!(owner: owner, status_key: :completed) }

    before { session_login!(owner) }

    it "names the catalogue in English on the order page, the order list and the invoice" do
      quote!

      get job_order_path(order)
      expect(page_text).to include("3D Print - PLA (Materials)", "Polish")
      get job_orders_path
      expect(page_text).to include("3D Print")
      get job_order_invoice_path(order)
      expect(page_text).to include("Print A - PLA (Materials)", "Print A - Polish (Option)")
    end

    it "names the catalogue in French on French order pages" do
      quote!
      translate!

      get job_order_path(order), params: fr
      expect(page_text).to include("Impression 3D - Plastique PLA (Matériaux)", "Polissage")
      expect(page_text).not_to include("Materials")
      get job_orders_path, params: fr
      expect(page_text).to include("Impression 3D")
      get job_order_invoice_path(order), params: fr
      expect(page_text).to include("Print A - Plastique PLA (Matériaux)", "Print A - Polissage")
      expect(page_text).not_to include("Materials", "Polish")
    end
  end

  describe "staff pages", mutant_expression: ["JobOrdersController#show", "JobOrdersController#admin"] do
    let(:staff) { create(:user, :staff) }

    before do
      quote!
      order.job_order_statuses.create!(job_status: JobStatus.find_by!(name: JobStatus::STATUS_NAMES[:staff_approval]),
        user: staff)
      session_login!(staff)
    end

    def quote_form = Nokogiri::HTML(response.body).at_css("#quote-modal-rendered").text.squish

    it "names the catalogue in English in the quote form" do
      get job_order_path(order)

      expect(quote_form).to include("3D Print - PLA (Materials)", "Polish")
    end

    it "names the catalogue in French in the quote form on French pages" do
      translate!

      get job_order_path(order), params: fr

      expect(quote_form).to include("Impression 3D - Plastique PLA (Matériaux)", "Polissage")
      expect(quote_form).not_to include("Materials")
    end

    it "keeps the English job type names on the staff order list, which its filter matches" do
      translate!
      get admin_job_orders_path, params: fr

      html = Nokogiri::HTML(response.body)
      expect(html.css("input[name='job_type_filter[]']").map { |box| box["value"] }).to include("3D Print")
      expect(html.at_css("label[for='job_type_#{job_type.id}']").text.squish).to eq("3D Print")
      expect(page_text).not_to include("Impression 3D")
    end
  end

  describe "admin forms" do
    let(:admin) { create(:user, :admin) }

    before { session_login!(admin) }

    {
      "job type" => [:new_admin_job_type_path, :edit_admin_job_type_path, :job_type, %w[name description comments]],
      "service group" => [:new_admin_job_service_group_path, :edit_admin_job_service_group_path, :group,
        %w[name description]],
      "service" => [:new_admin_job_service_path, :edit_admin_job_service_path, :service, %w[name description]],
      "option" => [:new_admin_job_option_path, :edit_admin_job_option_path, :option, %w[name description]]
    }.each do |label, (new_path, edit_path, record, fields)|
      it "shows the English and French #{label} fields, French optional" do
        model = public_send(record)
        [public_send(new_path), public_send(edit_path, model)].each do |path|
          get path
          html = Nokogiri::HTML(response.body)
          param = model.model_name.param_key
          fields.each do |field|
            expect(html.at_css("[name='#{param}[#{field}]']")).to be_present
            french = html.at_css("[name='#{param}[#{field}_fr]']")
            expect(french).to be_present
            expect(french["required"]).to be_nil
          end
        end
      end
    end

    it "saves the English and French job type texts" do
      post admin_job_types_path, params: { job_type: {
        name: "Laser Engrave", name_fr: "Gravure laser", comments: "Bring wood", comments_fr: "Apportez du bois",
        service_fee: 3, multiple_files: false
      } }
      expect(JobType.find_by!(name: "Laser Engrave"))
        .to have_attributes(name_fr: "Gravure laser", comments: "Bring wood", comments_fr: "Apportez du bois")

      patch admin_job_type_path(job_type), params: { job_type: { name_fr: "Impression 3D" } }
      expect(job_type.reload).to have_attributes(name: "3D Print", name_fr: "Impression 3D")
    end

    it "saves the job type description typed on the form" do
      post admin_job_types_path,
           params: { job_type: { name: "Laser Engrave", description: "Engrave wood", service_fee: 3 } }
      expect(JobType.find_by!(name: "Laser Engrave").description).to eq("Engrave wood")

      patch admin_job_type_path(job_type), params: { job_type: { description: "Print any file" } }
      expect(job_type.reload.description).to eq("Print any file")

      patch admin_job_type_path(job_type), params: { job_type: { description_fr: "Imprimer n'importe quel fichier" } }
      expect(job_type.reload)
        .to have_attributes(description: "Print any file", description_fr: "Imprimer n'importe quel fichier")
    end

    it "refuses a text field setting outside the list with a message and creates nothing" do
      expect do
        post admin_job_service_groups_path, params: { job_service_group: {
          name: "Odd", job_type_id: job_type.id, text_field: "bogus"
        } }
      end.not_to change(JobServiceGroup, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(Nokogiri::HTML(response.body).css("#error_explanation li").map(&:text))
        .to include(a_string_including("Selection is not valid."))
    end

    it "saves the English and French service group texts" do
      post admin_job_service_groups_path, params: { job_service_group: {
        name: "Colours", name_fr: "Couleurs", description: "Pick one", description_fr: "Choisissez-en une",
        job_type_id: job_type.id
      } }
      expect(JobServiceGroup.find_by!(name: "Colours"))
        .to have_attributes(name_fr: "Couleurs", description: "Pick one", description_fr: "Choisissez-en une")

      patch admin_job_service_group_path(group),
        params: { job_service_group: { name: "Materials", name_fr: "Matériaux" } }
      expect(JobServiceGroup.not_deleted.find_by!(name: "Materials").name_fr).to eq("Matériaux")
    end

    it "saves the English and French service texts" do
      post admin_job_services_path, params: { job_service: {
        name: "PETG", name_fr: "PETG fr", description: "Tough", description_fr: "Solide", unit: "g",
        internal_price: 1, external_price: 2, required: false, job_service_group_id: group.id
      } }
      expect(JobService.find_by!(name: "PETG")).to have_attributes(name_fr: "PETG fr", description: "Tough",
        description_fr: "Solide")

      patch admin_job_service_path(service),
        params: { job_service: { name: "PLA", description_fr: "Plastique simple" } }
      expect(JobService.not_deleted.find_by!(name: "PLA")).to have_attributes(description: "Plain plastic",
        description_fr: "Plastique simple")
    end

    it "saves the English and French option texts" do
      post admin_job_options_path, params: { job_option: {
        name: "Sanding", name_fr: "Ponçage", description: "Smooth", description_fr: "Lisse", fee: 2, need_files: false,
        is_job_wide: false, job_type_ids: [job_type.id]
      } }
      expect(JobOption.find_by!(name: "Sanding")).to have_attributes(name_fr: "Ponçage", description: "Smooth",
        description_fr: "Lisse")

      patch admin_job_option_path(option), params: { job_option: { name: "Polish", name_fr: "Polissage" } }
      expect(JobOption.not_deleted.find_by!(name: "Polish").name_fr).to eq("Polissage")
    end
  end
end
