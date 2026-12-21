# frozen_string_literal: true

# Exam answers can carry a French text beside the English one. Answer texts are Action Text rich
# texts, so the French text is an action_text_rich_texts row named "description_fr" for the answer
# and no column is added: up changes nothing. The migration exists so that rolling back to code
# without the French answer text stops while such texts exist, instead of leaving them unread.
class AddFrenchTextToAnswers < ActiveRecord::Migration[8.1]
  # Raised by #down while an answer has a French text.
  class FrenchTextRecorded < StandardError; end

  def up; end

  # Refuses while any answer has a French text with content (a rich text that is empty once its
  # markup is removed is not text); otherwise changes nothing.
  def down
    recorded = select_value(<<~SQL.squish).to_i
      SELECT COUNT(*) FROM action_text_rich_texts
      WHERE record_type = 'Answer' AND name = 'description_fr' AND btrim(regexp_replace(coalesce(body, ''), '<[^>]*>', '', 'g')) <> ''
    SQL
    return unless recorded.positive?

    raise FrenchTextRecorded,
          "answers hold #{recorded} French texts; export them before rolling back, nothing was changed"
  end
end
