# frozen_string_literal: true

require "rails_helper"

# A question's text as a member reads it in an exam: the English text on English pages, the French
# text on French pages, and the English text again when the French one is blank. Grading does not
# depend on the language. The admin question forms save both; French is optional.
RSpec.describe "Exam question text by language",
  type: :request,
  mutant_expression: [
    "ExamsController*",
    "ExamResponsesController*",
    "QuestionsController*",
  ] do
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

  # The answer editors of a question form: id, accessible name, placeholder, class and required flag,
  # either the English ones (answers_attributes_N_description) or the French ones (..._description_fr).
  def answer_editors(english:)
    editors(english:).map { |e| [e["id"], e["aria-label"], e["placeholder"], e["class"], e["required"]] }
  end

  # The text each answer editor starts with (its hidden input).
  def answer_inputs(english:)
    editors(english:).map { |e| doc.at_css("input##{e['input']}")["value"] }
  end

  def editors(english:)
    pattern = english ? /\Aquestion_answers_attributes_\d+_description\z/ : /\Aquestion_answers_attributes_\d+_description_fr\z/
    doc.css("trix-editor").select { |e| e["id"].match?(pattern) }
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

  # A question whose wrong answers were written in the reverse of their id order ("wrong 3", with the highest id,
  # first). The database returns the rows of an unordered query in no defined order: usually the order they were
  # written, but a row can land in free space left earlier in the table, so any order may come back. The form
  # lists them by id whatever that order is; the Question model spec pins the sorting on a load in a fixed order.
  def question_written_out_of_id_order
    create(:question, level: "Beginner").tap do |q|
      Answer.create!(question: q, correct: true, description: "right", description_fr: "<div>juste</div>")
      ids = reserve_ids(Answer, 3)
      [3, 2, 1].each do |n|
        Answer.create!(id: ids[n - 1], question: q, correct: false, description: "wrong #{n}", description_fr: "<div>faux #{n}</div>")
      end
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

    it "keeps the English description field on the new form, named by its aria-label with no visible label" do
      get new_question_path

      field = doc.at_css("textarea#question_description")
      expect(field.attributes.transform_values(&:value))
        .to eq("name" => "question[description]", "id" => "question_description", "required" => "required", "class" => "form-control",
               "placeholder" => "Write your question here...", "aria-label" => "Description")
      expect(doc.at_css("label[for=question_description]")).to be_nil
      feedback = field.next_element
      expect([feedback.name, feedback["class"], feedback.text.strip]).to eq(["div", "invalid-feedback", "Please provide the question description."])
    end

    it "keeps the English answer editors on the edit form" do
      get edit_question_path(question)

      expect(answer_editors(english: true)).to eq(
        [["question_answers_attributes_0_description", "Answer 1", "Write the answers here...", "form-control h-auto border-success", "required"],
         *(1..3).map do |i|
           ["question_answers_attributes_#{i}_description", "Answer #{i + 1}", "Write the answers here...", "form-control h-auto border-danger", "required"]
         end]
      )
      expect(answer_inputs(english: true)).to eq([first[:correct], *first[:wrongs]].map(&:description).map(&:to_trix_html))
    end

    it "lists the wrong answers on the edit form in the order they were added, whatever order the database returns" do
      reordered = question_written_out_of_id_order

      get edit_question_path(reordered, n_answers: 6)

      expect(answer_inputs(english: true).map { |html| Nokogiri::HTML(html).text.strip })
        .to eq(["right", "wrong 1", "wrong 2", "wrong 3", "", ""])
    end

    it "keeps the English answer editors on the new form" do
      get new_question_path

      expect(answer_editors(english: true)).to eq(
        (0..3).map do |i|
          ["question_answers_attributes_#{i}_description", "Answer #{i + 1}", "Answer #{i + 1}: Write the answer description here...",
           "form-control h-auto #{i.zero? ? 'border-success' : 'border-danger'}", "required"]
        end
      )
    end

    it "saves the English answers from the edit form, keeping their ids and which one is correct" do
      ids = [first[:correct], *first[:wrongs]].map(&:id)
      answers = ids.each_with_index.to_h { |id, i| [i.to_s, { id: id.to_s, description: "<div>choice #{i}</div>" }] }
      patch question_path(question), params: { question: { description: "Changed?", answers_attributes: answers } }

      expect(question.answers.order(:id).map { |a| [a.id, a.correct, a.description.to_plain_text] })
        .to eq(ids.each_with_index.map { |id, i| [id, i.zero?, "choice #{i}"] })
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

  describe "French answer text" do
    let(:french) { { first[:correct] => "<div>La scie</div>", first[:wrongs].first => "<div>La perceuse</div>" } }

    before do
      french.each { |answer, text| answer.update!(description_fr: text) }
      log_in!(student)
    end

    # The answer choices of the first question, keyed by answer id.
    def first_choices = choices.to_h { |id, _value, text| [id.to_i, text] }.slice(*[first[:correct], *first[:wrongs]].map(&:id))

    it "shows the French answers on a French exam page, the English text where none is set, with the same ids" do
      get exam_path(exam, locale: "fr")

      expect(first_choices).to eq(first[:correct].id => "La scie", first[:wrongs][0].id => "La perceuse",
                                  first[:wrongs][1].id => "wrong 1", first[:wrongs][2].id => "wrong 2")
      expect(choices.map(&:first)).to match_array(english_choices.map(&:first))
    end

    it "shows the English answers on an English exam page" do
      get exam_path(exam, locale: "en")

      expect(choices).to match_array(english_choices)
    end

    it "shows the French answers on a question already answered" do
      post exam_responses_path(format: :js), params: { exam_id: exam.id, answer_id: first[:wrongs].first.id }
      get exam_path(exam, locale: "fr")

      expect(first_choices).to include(first[:correct].id => "La scie", first[:wrongs][0].id => "La perceuse")
    end

    it "shows the English answer when the French rich text is empty" do
      first[:correct].update!(description_fr: "")
      get exam_path(exam, locale: "fr")

      expect(first_choices[first[:correct].id]).to eq(first[:correct].description.to_plain_text)
    end

    it "grades by the answer chosen, whatever the language" do
      fixture[:questions].each do |q|
        post exam_responses_path(format: :js, locale: "fr"), params: { exam_id: exam.id, answer_id: q[:correct].id }
      end
      perform_enqueued_jobs { post finish_exam_exams_path(exam_id: exam.id, locale: "fr") }

      expect(exam.reload).to have_attributes(status: Exam::STATUS[:passed], score: 100)
      expect(ExamResponse.where(exam_question: exam.exam_questions).pluck(:answer_id, :correct))
        .to match_array(fixture[:questions].map { |q| [q[:correct].id, true] })
    end
  end

  describe "French answer fields" do
    let(:admin) { create(:user, :admin, space: create(:space)) }

    before { log_in!(admin) }

    it "offers an optional French editor beside each English answer on the edit form, filled with the French text" do
      first[:correct].update!(description_fr: "<div>La scie</div>")
      get edit_question_path(question, locale: "fr")

      expect(answer_editors(english: false)).to eq(
        (0..3).map do |i|
          ["question_answers_attributes_#{i}_description_fr", "Réponse #{i + 1} en français (facultatif)", nil, "form-control h-auto mt-2", nil]
        end
      )
      expect(answer_inputs(english: false).first).to include("La scie")
    end

    it "lists the French editors in the same order as the English ones, the wrong answers in the order they were added" do
      get edit_question_path(question_written_out_of_id_order, locale: "fr")

      expect(answer_inputs(english: false).map { |html| Nokogiri::HTML(html).text.strip }).to eq(["juste", "faux 1", "faux 2", "faux 3"])
    end

    it "offers an optional French editor beside each answer on the new form" do
      get new_question_path

      expect(answer_editors(english: false).map(&:second)).to eq((1..4).map { |i| "Answer #{i} in French (optional)" })
    end

    it "saves the English and French answers from the edit form, French being optional" do
      ids = [first[:correct], *first[:wrongs]].map(&:id)
      answers = ids.each_with_index.to_h do |id, i|
        [i.to_s, { id: id.to_s, description: "<div>choice #{i}</div>", description_fr: i.zero? ? "<div>choix 0</div>" : "" }]
      end
      patch question_path(question), params: { question: { answers_attributes: answers } }

      expect(question.answers.order(:id).map { |a| [a.id, a.correct, a.description.to_plain_text, a.description_fr.to_plain_text] })
        .to eq(ids.each_with_index.map { |id, i| [id, i.zero?, "choice #{i}", i.zero? ? "choix 0" : ""] })
    end

    it "saves the French answers from the new form" do
      answers = { "0" => { description: "a", description_fr: "<div>a fr</div>" }, "1" => { description: "b", description_fr: "" } }
      post questions_path, params: { question: { description: "Cut?", level: "Beginner", training_ids: [fixture[:training].id.to_s],
                                                 answers_attributes: answers } }

      expect(Question.order(:id).last.answers.order(:id).map { |a| [a.correct, a.description.to_plain_text, a.description_fr.to_plain_text] })
        .to eq([[true, "a", "a fr"], [false, "b", ""]])
    end
  end
end
