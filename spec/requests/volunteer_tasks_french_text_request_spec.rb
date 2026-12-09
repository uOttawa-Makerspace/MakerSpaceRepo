# frozen_string_literal: true

require "rails_helper"

# A volunteer task's title and description as volunteers read them: the English text on English
# pages and in English mail, the French text on French pages and in French mail, and the English
# text again when the French one is blank. Staff pages keep the English title. The task forms save
# both; French is optional.
RSpec.describe "Volunteer task title and description by language",
  type: :request,
  mutant_expression: ["VolunteerTasksController*", "VolunteersController*"] do
  include VolunteerSpecHelpers

  let(:space) { create(:space) }
  let(:staff) { create(:user, :staff) }
  let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }
  let!(:task) do
    create(:volunteer_task, title: "setup crew", description: "Carry the tables before the event", space:, user: staff)
  end

  # Some lists show the title as stored, others capitalized.
  def page_text = Nokogiri::HTML(response.body).at_css("body").text.gsub(/[[:space:]]+/, " ")

  def searchable_text = Nokogiri::HTML(response.body).at_css("[data-searchable-text]")["data-searchable-text"]

  # Every volunteer page that names the task, with the task set up so that page lists it.
  def volunteer_pages
    {
      "task list" => volunteer_tasks_path,
      "task page" => volunteer_task_path(task),
      "my tasks" => my_tasks_volunteer_tasks_path,
      "my stats" => my_stats_volunteers_path,
      "task requests" => volunteer_task_requests_path,
      "hours" => volunteer_hours_path,
      "home page" => root_path
    }
  end

  def join_and_request
    create(:volunteer_task_join, volunteer_task: task, user: volunteer, user_type: "Volunteer", active: true, state: "joined")
    create(:volunteer_task_request, :approved, volunteer_task: task, user: volunteer)
    create(:volunteer_hour, :not_processed, volunteer_task: task, user: volunteer)
  end

  def deliver_task_mails(locale)
    volunteer.update!(locale:)
    staff.update!(locale:)
    request = create(:volunteer_task_request, :not_processed, volunteer_task: task, user: volunteer)
    ActionMailer::Base.deliveries.clear
    MsrMailer.send_notification_to_staff_for_joining_task(task.id, volunteer.id, staff.id).deliver_now
    MsrMailer.send_notification_to_volunteer_for_joining_task(task.id, volunteer.id, staff.id).deliver_now
    MsrMailer.send_notification_for_task_request(task.id, volunteer.id).deliver_now
    MsrMailer.send_notification_for_task_request_update(request.id).deliver_now
    ActionMailer::Base.deliveries
  end

  def mail_text(mail) = Nokogiri::HTML(mail.html_part&.body&.decoded || mail.body.decoded).text.gsub(/[[:space:]]+/, " ")

  describe "English text" do
    before do
      join_and_request
      vol_login!(volunteer)
    end

    %w[en fr].each do |locale|
      it "names the task by its English title on every volunteer page (#{locale})" do
        volunteer_pages.each do |name, path|
          get path, params: { locale: }
          expect(response).to have_http_status(:ok), name
          expect(page_text.downcase).to include("setup crew"), name
        end
      end

      it "shows the English description on the task page (#{locale})" do
        get volunteer_task_path(task, locale:)

        expect(page_text).to include("Carry the tables before the event")
      end
    end

    it "searches the task list by the English title and description" do
      get volunteer_tasks_path(locale: "fr")

      expect(searchable_text).to include("setup crew", "carry the tables before the event")
    end

    %w[en fr].each do |locale|
      it "names the task by its English title in the task mails and their subjects (#{locale})" do
        mails = deliver_task_mails(locale)

        expect(mails.size).to eq(4)
        mails.each do |mail|
          expect(mail.subject).to include("Setup crew")
          expect(mail_text(mail)).to include("Setup crew")
        end
      end
    end
  end

  describe "French text" do
    before do
      task.update!(title_fr: "équipe de montage", description_fr: "Portez les tables avant l'événement")
      join_and_request
      vol_login!(volunteer)
    end

    it "names the task by its French title on every French volunteer page, never the English one" do
      volunteer_pages.each do |name, path|
        get path, params: { locale: "fr" }
        expect(page_text.downcase).to include("équipe de montage"), name
        expect(page_text.downcase).not_to include("setup crew"), name
      end
    end

    it "keeps the English title on English pages" do
      volunteer_pages.each do |name, path|
        get path, params: { locale: "en" }
        expect(page_text.downcase).to include("setup crew"), name
        expect(page_text.downcase).not_to include("équipe de montage"), name
      end
    end

    it "shows the French description on a French task page and searches by the French text" do
      get volunteer_task_path(task, locale: "fr")
      expect(page_text).to include("Portez les tables avant l'événement")
      expect(page_text).not_to include("Carry the tables")

      get volunteer_tasks_path(locale: "fr")
      expect(searchable_text).to include("équipe de montage", "portez les tables")
    end

    it "shows the English title and description on a French page when the French text is blank" do
      task.update!(title_fr: " ", description_fr: "")
      get volunteer_task_path(task, locale: "fr")

      expect(page_text).to include("Setup crew", "Carry the tables before the event")
    end

    it "names the task by its French title in the mails and subjects of members who saved French" do
      mails = deliver_task_mails("fr")

      expect(mails.size).to eq(4)
      mails.each do |mail|
        expect(mail.subject).to include("Équipe de montage")
        expect(mail_text(mail)).to include("Équipe de montage")
        expect(mail_text(mail)).not_to include("Setup crew")
      end
    end

    it "keeps the English title in the mails of members who saved English" do
      deliver_task_mails("en").each do |mail|
        expect(mail.subject).to include("Setup crew")
        expect(mail_text(mail)).not_to include("Équipe de montage")
      end
    end

    it "keeps the English title on the staff volunteer list" do
      vol_login!(staff)
      get volunteer_list_volunteers_path(locale: "fr")

      expect(response).to have_http_status(:ok)
      expect(page_text.downcase).to include("setup crew")
      expect(page_text.downcase).not_to include("équipe de montage")
    end
  end

  describe "task forms", mutant_expression: ["VolunteerTasksController#create", "VolunteerTasksController#update"] do
    before { vol_login!(staff) }

    def doc = Nokogiri::HTML(response.body)

    def attributes_of(css) = doc.at_css(css).attributes.transform_values(&:value).except("value")

    def task_params(**overrides)
      { volunteer_task: { title: "Tidy", description: "Tidy the shelves", space_id: space.id, joins: 1, category: "Events",
                          cc: 1, hours: 1, **overrides } }
    end

    it "keeps the English title and description fields on the new and edit forms" do
      [new_volunteer_task_path, edit_volunteer_task_path(task)].each do |path|
        get path
        expect(attributes_of("input#volunteer_task_title"))
          .to include("name" => "volunteer_task[title]", "required" => "required", "class" => "form-control form-control-lg"), path
        expect(attributes_of("textarea#volunteer_task_description"))
          .to include("name" => "volunteer_task[description]", "required" => "required", "class" => "form-control", "rows" => "5"), path
        expect(doc.at_css("label[for=volunteer_task_title]").text.gsub(/\s+/, " ").strip).to eq("Task Title *"), path
      end
    end

    it "saves the English title and description from the new and edit forms" do
      post volunteer_tasks_path, params: task_params
      expect(VolunteerTask.order(:id).last).to have_attributes(title: "Tidy", description: "Tidy the shelves")

      patch volunteer_task_path(task), params: task_params(title: "Setup", description: "Set up")
      expect(task.reload).to have_attributes(title: "Setup", description: "Set up")
    end

    it "offers optional French title and description fields on the new and edit forms" do
      task.update!(title_fr: "Montage", description_fr: "Monter")
      [[new_volunteer_task_path(locale: "fr"), nil, nil], [edit_volunteer_task_path(task, locale: "fr"), "Montage", "Monter"]]
        .each do |path, title_fr, description_fr|
          get path
          title = doc.at_css("input#volunteer_task_title_fr")
          description = doc.at_css("textarea#volunteer_task_description_fr")
          expect([title["name"], title["required"], title["value"]]).to eq(["volunteer_task[title_fr]", nil, title_fr]), path
          expect([description["name"], description["required"], description.text.strip.presence])
            .to eq(["volunteer_task[description_fr]", nil, description_fr]), path
          expect(doc.at_css("label[for=volunteer_task_title_fr]").text.strip).to eq("Titre de la tâche en français (facultatif)"), path
        end
    end

    it "saves the French title and description from the new and edit forms, French being optional" do
      post volunteer_tasks_path, params: task_params(title_fr: "Ranger", description_fr: "Ranger les étagères")
      expect(VolunteerTask.order(:id).last).to have_attributes(title: "Tidy", title_fr: "Ranger", description_fr: "Ranger les étagères")

      post volunteer_tasks_path, params: task_params(title: "Sweep", title_fr: "", description_fr: "")
      expect(VolunteerTask.order(:id).last).to have_attributes(title: "Sweep", title_fr: "", description_fr: "")

      patch volunteer_task_path(task), params: task_params(title_fr: "Montage", description_fr: "Monter")
      expect(task.reload).to have_attributes(title: "Tidy", title_fr: "Montage", description_fr: "Monter")
    end
  end
end
