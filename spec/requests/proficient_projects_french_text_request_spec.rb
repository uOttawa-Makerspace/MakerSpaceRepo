# frozen_string_literal: true

require "rails_helper"

# A proficient project's title and description as members read them, on the project pages, the
# cart, their orders and kits, and the mails they receive: the English text on English pages and
# mails, the French text on French ones, and the English text again when the French one is blank.
# Staff pages keep the English title. The admin forms save both; French is optional.
RSpec.describe "Proficient project title and description by language", type: :request,
  mutant_expression: [
    "ProficientProjectsController*",
    "CartsController*",
    "OrdersController*",
    "ProjectKitsController*",
    "OrderItemsController*",
  ] do
  include ActiveJob::TestHelper

  let(:skill) { create(:skill, name: "Technical") }
  let(:training) { create(:training, name_en: "Laser", skill:) }
  let!(:project) do
    create(:proficient_project, :with_files, training:, title: "Laser coaster", description: "<p>Cut a coaster</p>")
  end
  let(:member) { create(:user, :regular_user, locale: "fr") }

  before do
    block_external_http!
    ActionMailer::Base.deliveries.clear
    log_in!(member)
  end

  def doc = Nokogiri::HTML(response.body)

  def page_text = doc.text.squish

  def completed_order_item
    create(:order_item, order: create(:order, :completed, user_id: member.id), proficient_project: project,
                        admin_comments: "")
  end

  def deliver(&build_mail)
    build_mail.call.deliver_later
    perform_enqueued_jobs
    CGI.unescapeHTML(ActionMailer::Base.deliveries.last.body.decoded)
  end

  def close_cart_before_the_lock
    completed = OrderStatus.find_by!(name: "Completed")
    allow_any_instance_of(Order).to receive(:change_items!).and_wrap_original do |m, *args, &block|
      m.receiver.update_columns(status: "completed", order_status_id: completed.id)
      m.call(*args, &block)
    end
  end

  shared_examples "the English text" do |locale, cart_label|
    it "shows the English title on the project cards and in the project details (#{locale})" do
      get proficient_projects_path(locale:)
      expect(doc.css("h6.fw-bold strong").map(&:text)).to include("Laser coaster")
      expect(doc.at_css("[data-name=proficient-project]")["data-title"]).to eq("Laser coaster")

      get proficient_project_proficient_project_modal_path(project, locale:)
      expect(page_text).to include("Title: Laser coaster", "Cut a coaster")
    end

    it "shows the English title and description on the project page (#{locale})" do
      later = create(:proficient_project, :with_files, training:, title: "Laser box")
      create(:project_requirement, proficient_project: later, required_project: project)
      completed_order_item
      get proficient_project_path(project, locale:)

      expect(doc.at_css("h1").text.strip).to eq("Laser coaster")
      expect(page_text).to include("Cut a coaster", "Laser box")
    end

    it "shows the English title in the cart, the orders and the kits (#{locale})" do
      cart_for(member).order_items.create!(proficient_project: project, quantity: 1)
      get carts_path(locale:)
      expect(page_text).to include("#{cart_label} Laser coaster")

      completed_order_item
      get orders_path(locale:)
      expect(doc.css("td b a").map(&:text)).to include("Laser coaster")

      create(:project_kit, user: member, proficient_project: project)
      get project_kits_path(locale:)
      expect(doc.css("tbody td p").map(&:text)).to include("Laser coaster")
    end
  end

  describe "English text", mutant_expression: ["OrderItemsController#create", "OrderItemsController#update"] do
    include_examples "the English text", "en", "Proficient Project:"
    include_examples "the English text", "fr", "Projet de compétence :"

    it "names the English title in the member's project mails, whatever their language" do
      expect(deliver { MsrMailer.send_kit_email(member, project.id) }).to include("projet Laser coaster")
      expect(deliver { MsrMailer.send_user_pp_evaluation(project, member) }).to include("(Laser coaster)")
      expect(deliver { MsrMailer.send_results_pp(completed_order_item, member, "Passed") }).to include("Laser coaster")
    end

    it "lists the English title in a refused update of a checked-out cart" do
      post order_items_path, params: { order_item: { proficient_project_id: project.id, quantity: 1 } }
      item = member.orders.last.order_items.first
      close_cart_before_the_lock
      patch order_item_path(item, locale: "fr"), params: { order_item: { quantity: 3 } }, xhr: true

      expect(response.body).to include("Laser coaster")
    end
  end

  describe "French text" do
    before { project.update!(title_fr: "Sous-verre au laser", description_fr: "<p>Découpez un sous-verre</p>") }

    it "shows the French title on the project cards and in the project details of a French page" do
      get proficient_projects_path(locale: "fr")
      expect(doc.css("h6.fw-bold strong").map(&:text)).to include("Sous-verre au laser")
      expect(doc.at_css("[data-name=proficient-project]")["data-title"]).to eq("Sous-verre au laser")

      get proficient_project_proficient_project_modal_path(project, locale: "fr")
      expect(page_text).to include("Title: Sous-verre au laser", "Découpez un sous-verre")
      expect(page_text).not_to include("Cut a coaster")
    end

    it "shows the French title and description on a French project page, and the English ones on an English page" do
      later = create(:proficient_project, :with_files, training:, title: "Laser box", title_fr: "Boîte au laser")
      create(:project_requirement, proficient_project: later, required_project: project)
      completed_order_item

      get proficient_project_path(project, locale: "fr")
      expect(doc.at_css("h1").text.strip).to eq("Sous-verre au laser")
      expect(page_text).to include("Découpez un sous-verre", "Boîte au laser")

      get proficient_project_path(project, locale: "en")
      expect(doc.at_css("h1").text.strip).to eq("Laser coaster")
    end

    it "shows the French title in the cart, the orders and the kits of French pages" do
      cart_for(member).order_items.create!(proficient_project: project, quantity: 1)
      get carts_path(locale: "fr")
      expect(page_text).to include("Projet de compétence : Sous-verre au laser")

      completed_order_item
      get orders_path(locale: "fr")
      expect(doc.css("td b a").map(&:text)).to include("Sous-verre au laser")

      create(:project_kit, user: member, proficient_project: project)
      get project_kits_path(locale: "fr")
      expect(doc.css("tbody td p").map(&:text)).to include("Sous-verre au laser")
    end

    it "keeps the English title on the staff requests list" do
      item = completed_order_item
      item.update!(status: "Waiting for approval")
      log_in!(create(:user, :admin))
      get requests_proficient_projects_path(locale: "fr")

      expect(page_text).to include("Laser coaster")
      expect(page_text).not_to include("Sous-verre au laser")
    end

    it "names the French title in the project mails of a member who saved French" do
      expect(deliver { MsrMailer.send_kit_email(member, project.id) }).to include("projet Sous-verre au laser")
      expect(deliver { MsrMailer.send_user_pp_evaluation(project, member) }).to include("(Sous-verre au laser)")
      expect(deliver { MsrMailer.send_results_pp(completed_order_item, member, "Passed") })
        .to include("Sous-verre au laser")
    end

    it "names the English title in the project mails of a member who saved English" do
      member.update!(locale: "en")

      expect(deliver { MsrMailer.send_kit_email(member, project.id) }).to include("your Laser coaster project")
    end

    it "names the English title in the mails and pages when the French title is blank" do
      project.update!(title_fr: " ", description_fr: "")
      expect(deliver { MsrMailer.send_kit_email(member, project.id) }).to include("projet Laser coaster")

      get proficient_project_proficient_project_modal_path(project, locale: "fr")
      expect(page_text).to include("Title: Laser coaster", "Cut a coaster")
    end

    it "lists the French title in a refused update of a checked-out cart on a French page" do
      post order_items_path, params: { order_item: { proficient_project_id: project.id, quantity: 1 } }
      item = member.orders.last.order_items.first
      close_cart_before_the_lock
      patch order_item_path(item, locale: "fr"), params: { order_item: { quantity: 3 } }, xhr: true

      expect(response.body).to include("Sous-verre au laser")
    end
  end

  describe "the admin forms",
    mutant_expression: [
      "ProficientProjectsController#new",
      "ProficientProjectsController#edit",
      "ProficientProjectsController#create",
      "ProficientProjectsController#update",
    ] do
    let(:fields) do
      { title: "Engraved tag", description: "<p>Engrave</p>", training_id: training.id, level: "Beginner", cc: 0,
        has_project_kit: false, is_virtual: false }
    end

    before { log_in!(create(:user, :admin)) }

    it "shows the English and French fields side by side, French not required" do
      [new_proficient_project_path, edit_proficient_project_path(project)].each do |path|
        get path
        expect(doc.at_css("[name='proficient_project[title]']")).to be_present
        expect(doc.at_css("[name='proficient_project[title_fr]']")["required"]).to be_nil
        expect(doc.css("input[type=hidden][name='proficient_project[description_fr]']").size).to eq(1)
      end
    end

    it "keeps the English fields' ids and the required marker of the new form" do
      get new_proficient_project_path

      expect(doc.at_css(".required > label[for=repository_title]").text).to eq("Title")
      expect(doc.at_css("input#repository_title[name='proficient_project[title]']")["required"]).to be_nil
      expect(doc.at_css(".required > label#proficient_project_description_label[for=redactor]")).to be_present
      expect(doc.at_css("trix-editor#redactor")["aria-labelledby"]).to eq("proficient_project_description_label")
      expect(doc.css(".required > label").map(&:text)).not_to include(a_string_including("in French"))
    end

    it "keeps the English fields' ids and required flags on the edit form" do
      get edit_proficient_project_path(project)

      expect(doc.at_css("label[for=repository_title]").text).to eq("Title")
      expect(doc.at_css("input#repository_title")["required"]).to be_present
      expect(doc.at_css("trix-editor#redactor")["required"]).to be_present
      expect(doc.at_css(".required > label[for=repository_title], .required > label[for=redactor]")).to be_nil
    end

    it "saves both languages from the new form, and a project with no French text" do
      post proficient_projects_path,
           params: { proficient_project: fields.merge(title_fr: "Étiquette gravée", description_fr: "<p>Graver</p>") }
      expect(ProficientProject.find_by(title: "Engraved tag"))
        .to have_attributes(title_fr: "Étiquette gravée", description_fr: "<p>Graver</p>")

      post proficient_projects_path, params: { proficient_project: fields.merge(title: "Plain tag") }
      expect(ProficientProject.find_by(title: "Plain tag")).to have_attributes(title_fr: nil, description_fr: nil)
    end

    it "updates the French text from the edit form, leaving the English one" do
      patch proficient_project_path(project),
            params: { proficient_project: { title_fr: "Sous-verre", description_fr: "<p>Laser</p>" } }

      expect(project.reload).to have_attributes(title: "Laser coaster", title_fr: "Sous-verre",
                                                description: "<p>Cut a coaster</p>", description_fr: "<p>Laser</p>")
    end
  end
end
