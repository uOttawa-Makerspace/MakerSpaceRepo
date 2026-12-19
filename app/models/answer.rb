class Answer < ApplicationRecord
  include Translatable

  belongs_to :question, optional: true
  has_many :exam_responses, dependent: :nullify
  has_rich_text :description
  has_rich_text :description_fr

  # The rich text associations of the English and French texts, for preloading.
  TEXTS = %i[rich_text_description rich_text_description_fr].freeze

  # The answer as members read it in an exam: French on French pages when set, English otherwise.
  translates :description, prefix: "localized_", bare_en: true
end
