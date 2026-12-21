class Question < ApplicationRecord
  include SniffedUploadValidation
  include Translatable
  include KeepsStoredAttachments

  belongs_to :user, optional: true
  has_and_belongs_to_many :trainings
  has_many :exam_questions, dependent: :nullify
  has_many :exams, through: :exam_questions
  has_many :answers, dependent: :destroy

  MINIMUM_ANSWERS = 2

  has_many :exam_responses, through: :exam_questions

  def response_for_exam(exam)
    exam_responses.joins(:exam).find_by("exams.id": exam.id)
  end

  accepts_nested_attributes_for :answers

  # The question as members read it: French on French pages when set, English otherwise.
  translates :description, prefix: "localized_", bare_en: true

  # Rules of the admin question form, checked when a question is created or edited there.
  with_options on: :question_form do
    validates :description, presence: true
    validates :level, inclusion: { in: TrainingLevel::ALL }
    validate :answers_have_text
    validate :at_least_two_answers
    validate :exactly_one_correct_answer
  end
  has_many_attached :images
  validates_sniffed_upload :images, max_size: IMAGE_MAX_SIZE
  validates :images,
            file_content_type: {
              allow: %w[image/jpeg image/png],
              if: -> { images.attached? }
            }

  # Saves form changes (including trainings and answers) only when the form rules pass.
  def update_from_form(attributes)
    with_transaction_returning_status do
      preload_answer_texts
      assign_attributes(keeping_stored(attributes, :images))
      next false unless valid?(:question_form)
      preload_answer_embeds
      save(validate: false)
    end
  end

  # Removes one wrong answer, unless that would leave fewer than the minimum. The question row is
  # locked so two removals at once cannot both pass the count. Returns whether the answer was removed.
  def remove_answer(answer_id)
    with_lock do
      answer = answers.where(correct: false).find(answer_id)
      next false unless answers.count > MINIMUM_ANSWERS
      answer.destroy
      true
    end
  end

  # The answers in the order the edit form lists them: the correct one first, then the others in the order they
  # were added, and answers not saved yet last.
  def answers_in_form_order
    saved, unsaved = answers.partition(&:persisted?)
    saved.sort_by { |answer| [answer.correct ? 0 : 1, answer.id] } + unsaved
  end

  # Loads the stored answers with their texts together, so reading each text costs no query of its own:
  # both languages by default (the form), or the ones given (the admin show page reads English only).
  def preload_answer_texts(texts = Answer::TEXTS)
    ActiveRecord::Associations::Preloader.new(records: [self], associations: { answers: texts }).call
  end

  private

  # Checks the answers built or submitted with the form.
  def answers_have_text
    return if answers.target.reject(&:marked_for_destruction?).all? { |answer| answer.description.present? }
    errors.add(:base, :answer_text_required)
  end

  # Saving checks each changed text for embedded files, so they are loaded together before the save.
  def preload_answer_embeds
    texts = answers.target.flat_map { |answer| Answer::TEXTS.map { |text| answer.public_send(text) } }.compact
    ActiveRecord::Associations::Preloader.new(records: texts, associations: :embeds_attachments).call
  end

  # Counts the answers that remain once the ones marked for removal are gone.
  def at_least_two_answers
    return if answers.to_a.count { |answer| !answer.marked_for_destruction? } >= MINIMUM_ANSWERS
    errors.add(:base, :two_answers_required)
  end

  def exactly_one_correct_answer
    return if answers.to_a.count(&:correct) == 1
    errors.add(:base, :one_correct_answer)
  end
end
