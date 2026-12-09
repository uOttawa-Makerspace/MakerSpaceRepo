# frozen_string_literal: true

require "rails_helper"

# A learning module's title and description as members read them: the English text on English
# pages, the French text on French pages, and the English text again when the French one is blank.
# The admin form saves both; French is optional.
RSpec.describe "Learning module title and description by language", type: :request,
  mutant_expression: ["LearningAreaController*", "LearningModuleTrackController*"] do
  let(:skill) { create(:skill, name: "Fabrication") }
  let(:training) { create(:training, name_en: "Laser", skill:) }
  let!(:learning_module) do
    create(:learning_module, training:, title: "Cutting basics", description: "<p>Start the laser</p>")
  end

  def doc = Nokogiri::HTML(response.body)

  def card_titles = doc.css("[data-id] h6").map { |h| h.text.strip }

  describe "English text" do
    before { sign_in_as(:regular) }

    %w[en fr].each do |locale|
      it "shows the English title on the module cards (#{locale})" do
        get learning_area_index_path(locale:)

        expect(card_titles).to eq(["Cutting basics"])
        expect(doc.at_css("a.learning-module-thumbnail-wrapper")["aria-label"]).to eq("Cutting basics")
      end

      it "shows the English title and description on the module page (#{locale})" do
        get learning_area_path(learning_module, locale:)

        expect(doc.at_css("h1").text.strip).to eq("Cutting basics")
        expect(doc.text).to include("Start the laser")
      end

      it "lists the English title as a next module on the skills track page (#{locale})" do
        get learning_module_track_index_path(locale:)

        expect(doc.css("ul li a").map { |a| a.text.strip }).to include("Cutting basics")
      end
    end

    it "shows the English description on a subskill page" do
      learning_module.update!(subskill: "Cutting")
      get subskill_learning_area_index_path("Cutting", locale: "fr")

      expect(doc.text).to include("Start the laser")
    end

    it "names a ready package's player by the English title" do
      ready = create(:learning_module, :with_scorm_object, training:, title: "Packaged")
      ExtractScormJob.perform_now(ready.id)
      get learning_area_path(ready, locale: "fr")

      expect(doc.css("iframe").map { |frame| frame["title"] }.uniq).to eq(["Packaged"])
    end
  end

  describe "French text" do
    before do
      learning_module.update!(title_fr: "Bases de la découpe", description_fr: "<p>Allumez le laser</p>")
      sign_in_as(:regular)
    end

    it "shows the French title on the module cards of a French page, and the English one on an English page" do
      get learning_area_index_path(locale: "fr")
      expect(card_titles).to eq(["Bases de la découpe"])
      expect(doc.at_css("a.learning-module-thumbnail-wrapper")["aria-label"]).to eq("Bases de la découpe")

      get learning_area_index_path(locale: "en")
      expect(card_titles).to eq(["Cutting basics"])
    end

    it "shows the French title and description on a French module page" do
      get learning_area_path(learning_module, locale: "fr")

      expect(doc.at_css("h1").text.strip).to eq("Bases de la découpe")
      expect(doc.text).to include("Allumez le laser")
      expect(doc.text).not_to include("Start the laser")
    end

    it "shows the French description on a French subskill page" do
      learning_module.update!(subskill: "Cutting")
      get subskill_learning_area_index_path("Cutting", locale: "fr")

      expect(doc.text).to include("Allumez le laser")
    end

    it "lists the French title as a next module on a French skills track page" do
      get learning_module_track_index_path(locale: "fr")

      expect(doc.css("ul li a").map { |a| a.text.strip }).to include("Bases de la découpe")
    end

    it "names a ready package's player by the French title on a French page" do
      ready = create(:learning_module, :with_scorm_object, training:, title: "Packaged", title_fr: "Paquet")
      ExtractScormJob.perform_now(ready.id)
      get learning_area_path(ready, locale: "fr")

      expect(doc.css("iframe").map { |frame| frame["title"] }.uniq).to eq(["Paquet"])
    end

    it "shows the English title and description on a French page when the French ones are blank" do
      learning_module.update!(title_fr: " ", description_fr: "")
      get learning_area_path(learning_module, locale: "fr")

      expect(doc.at_css("h1").text.strip).to eq("Cutting basics")
      expect(doc.text).to include("Start the laser")
    end
  end

  describe "the admin form",
    mutant_expression: [
      "LearningAreaController#new",
      "LearningAreaController#create",
      "LearningAreaController#update",
    ] do
    let(:fields) { { title: "Engraving", description: "<p>Engrave</p>", training_id: training.id, level: "beginner" } }

    before { sign_in_as(:admin) }

    it "shows the English and French fields side by side, French not required" do
      [new_learning_area_path, edit_learning_area_path(learning_module)].each do |path|
        get path
        expect(doc.at_css("[name='learning_module[title]']")).to be_present
        expect(doc.at_css("[name='learning_module[title_fr]']")["required"]).to be_nil
        expect(doc.css("input[type=hidden][name='learning_module[description_fr]']").size).to eq(1)
      end
    end

    it "keeps the English fields' ids, labels and placeholders" do
      get new_learning_area_path

      expect(doc.at_css("label[for=repository_title]").text).to eq("Title")
      expect(doc.at_css("input#repository_title[name='learning_module[title]']")["placeholder"])
        .to eq("Title of the learning module…")
      editor = doc.at_css("trix-editor#redactor")
      expect(editor["aria-labelledby"]).to eq("learning_module_description_label")
      expect(doc.at_css("label#learning_module_description_label[for=redactor]").text).to eq("Description")
      expect(doc.at_css("input[type=hidden]##{editor['input']}")["name"]).to eq("learning_module[description]")
    end

    it "saves both languages from the new form" do
      post learning_area_index_path,
           params: { learning_module: fields.merge(title_fr: "Gravure", description_fr: "<p>Graver</p>") }

      expect(LearningModule.find_by(title: "Engraving"))
        .to have_attributes(title_fr: "Gravure", description_fr: "<p>Graver</p>", description: "<p>Engrave</p>")
    end

    it "saves a module with no French text" do
      post learning_area_index_path, params: { learning_module: fields }

      expect(LearningModule.find_by(title: "Engraving")).to have_attributes(title_fr: nil, description_fr: nil)
    end

    it "updates the French text from the edit form, leaving the English one" do
      patch learning_area_path(learning_module),
            params: { learning_module: { title_fr: "Bases", description_fr: "<p>Laser</p>" } }

      expect(learning_module.reload).to have_attributes(title: "Cutting basics", title_fr: "Bases",
                                                        description: "<p>Start the laser</p>",
                                                        description_fr: "<p>Laser</p>")
    end
  end
end
