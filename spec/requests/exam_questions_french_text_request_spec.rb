# frozen_string_literal: true

require "rails_helper"

# A question's text as a member reads it in an exam: the English text on English pages, the French
# text on French pages, and the English text again when the French one is blank. Grading does not
# depend on the language. The admin question forms save both; French is optional.
RSpec.describe "Exam question text by language", type: :request do
  include ActiveJob::TestHelper

  let(:fixture) { build_exam_fixture(question_count: 2) }
  let(:student) { fixture[:user] }
  let(:first) { fixture[:questions].first }
  let(:question) { first[:question] }

  let(:exam) do
    create(:exam, user: student, training_session: fixture[:session], status: Exam::STATUS[:incomplete],
                  category: fixture[:training].name_en).tap do |exam|
      fixture[:questions].each { |q| ExamQuestion.create!(exam:, question: q[:question]) }
    end
  end

  def doc = Nokogiri::HTML(response.body)

  def question_texts = doc.css("h2 b").map { |b| b.text.strip }

  # Every answer choice on the page: the radio's id and value, and the text beside it.
  def choices
    doc.css("div.form-check").map do |choice|
      radio = choice.at_css("input[type=radio]")
      [radio["id"], radio["value"], choice.text.gsub(/[[:space:]]+/, " ").strip]
    end
  end

  # The name a screen reader gives a field: its aria-label, or the text of the label pointing at it.
  def accessible_name(field)
    field["aria-label"] || doc.at_css("label[for='#{field['id']}']").text.strip
  end

  def answer_all(correct:)
    fixture[:questions].each do |q|
      answer = correct ? q[:correct] : q[:wrongs].first
      post exam_responses_path(format: :js), params: { exam_id: exam.id, answer_id: answer.id }
    end
  end

  def english_choices
    fixture[:questions].flat_map do |q|
      [q[:correct], *q[:wrongs]].map { |a| [a.id.to_s, a.id.to_s, a.description.to_plain_text] }
    end
  end

  before { question.update!(description: "Which tool cuts acrylic?") }

  describe "English text" do
    before { log_in!(student) }

    %w[en fr].each do |locale|
      it "shows the English question and answers with their ids on the exam page (#{locale})" do
        get exam_path(exam, locale:)

        expect(question_texts).to eq(["Which tool cuts acrylic?", fixture[:questions].last[:question].description])
        expect(choices).to match_array(english_choices)
      end

      it "shows the English text on a question already answered (#{locale})" do
        post exam_responses_path(format: :js), params: { exam_id: exam.id, answer_id: first[:wrongs].first.id }
        get exam_path(exam, locale:)

        expect(question_texts.first).to eq("Which tool cuts acrylic?")
        expect(choices).to match_array(english_choices)
        expect(doc.at_css("input[checked]")["value"]).to eq(first[:wrongs].first.id.to_s)
      end
    end

    it "grades a correct exam as passed and a wrong one as failed" do
      answer_all(correct: true)
      perform_enqueued_jobs { post finish_exam_exams_path(exam_id: exam.id, locale: "fr") }

      expect(exam.reload).to have_attributes(status: Exam::STATUS[:passed], score: 100)
      expect(ExamResponse.where(exam_question: exam.exam_questions).pluck(:answer_id, :correct))
        .to match_array(fixture[:questions].map { |q| [q[:correct].id, true] })
    end
  end

  describe "admin forms" do
    let(:admin) { create(:user, :admin, space: create(:space)) }

    before { log_in!(admin) }

    it "saves the English question text from the new form" do
      post questions_path, params: { question: { description: "Cut?", level: "Beginner", training_ids: [fixture[:training].id.to_s],
                                                 answers_attributes: { "0" => { description: "a" }, "1" => { description: "b" } } } }

      expect(Question.order(:id).last).to have_attributes(description: "Cut?")
    end

    it "saves the English question text from the edit form" do
      patch question_path(question), params: { question: { description: "Changed?" } }

      expect(question.reload.description).to eq("Changed?")
    end

    it "keeps the English description field on the edit form" do
      get edit_question_path(question)

      field = doc.at_css("textarea#question_description")
      expect(field).to be_present
      expect(field.attributes.transform_values(&:value))
        .to include("name" => "question[description]", "required" => "required", "class" => "form-control",
                    "placeholder" => "Write your question here...")
      expect(field.text.strip).to eq("Which tool cuts acrylic?")
      expect(accessible_name(field)).to eq("Description")
    end

    it "keeps the English description field on the new form" do
      get new_question_path

      field = doc.at_css("textarea#question_description")
      expect(field.attributes.transform_values(&:value))
        .to include("name" => "question[description]", "required" => "required", "class" => "form-control",
                    "placeholder" => "Write your question here...")
      expect(accessible_name(field)).to eq("Description")
    end

    it "saves the English and French question text from the new form, French being optional" do
      answers = { "0" => { description: "a" }, "1" => { description: "b" } }
      post questions_path, params: { question: { description: "Cut?", description_fr: "Couper?", level: "Beginner",
                                                 training_ids: [fixture[:training].id.to_s], answers_attributes: answers } }
      expect(Question.order(:id).last).to have_attributes(description: "Cut?", description_fr: "Couper?")

      post questions_path, params: { question: { description: "Drill?", description_fr: "", level: "Beginner",
                                                 training_ids: [fixture[:training].id.to_s], answers_attributes: answers } }
      expect(Question.order(:id).last).to have_attributes(description: "Drill?", description_fr: "")
    end

    it "saves the French question text from the edit form and shows it there" do
      patch question_path(question), params: { question: { description: "Changed?", description_fr: "Changée?" } }
      expect(question.reload).to have_attributes(description: "Changed?", description_fr: "Changée?")

      get edit_question_path(question)
      field = doc.at_css("textarea#question_description_fr")
      expect(field.text.strip).to eq("Changée?")
      expect(field["required"]).to be_nil
      expect(accessible_name(field)).to eq("Description in French (optional)")
    end

    it "offers an optional French field on the new form" do
      get new_question_path(locale: "fr")

      field = doc.at_css("textarea#question_description_fr")
      expect(field["name"]).to eq("question[description_fr]")
      expect(field["required"]).to be_nil
      expect(accessible_name(field)).to eq("Description en français (facultatif)")
    end
  end

  describe "French question text" do
    before { log_in!(student) }

    it "shows the French question on a French exam page and the English one on an English page" do
      question.update!(description_fr: "Quel outil coupe l'acrylique?")

      get exam_path(exam, locale: "fr")
      expect(question_texts.first).to eq("Quel outil coupe l'acrylique?")

      get exam_path(exam, locale: "en")
      expect(question_texts.first).to eq("Which tool cuts acrylic?")
    end

    it "shows the French question on a question already answered" do
      question.update!(description_fr: "Quel outil coupe l'acrylique?")
      post exam_responses_path(format: :js), params: { exam_id: exam.id, answer_id: first[:correct].id }

      get exam_path(exam, locale: "fr")
      expect(question_texts.first).to eq("Quel outil coupe l'acrylique?")
    end

    [nil, "", "  "].each do |blank|
      it "shows the English question on a French page when the French text is #{blank.inspect}" do
        question.update!(description_fr: blank)

        get exam_path(exam, locale: "fr")
        expect(question_texts.first).to eq("Which tool cuts acrylic?")
      end
    end
  end
end
