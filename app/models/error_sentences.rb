# frozen_string_literal: true

# The plain text of an alert that names the problems of one or several records. One problem reads as it is.
# Several stand side by side, each ending as a sentence, and the same one is said once. The messages are read when
# it is called, so they are in the language of the request.
module ErrorSentences
  # A full stop, "!" or "?", then any closing quotes or brackets.
  ENDED = /[.!?](?:[[:space:]]*["'”’»)\]])*\z/

  module_function

  def of(*records) = join(records.flat_map { |record| record.errors.full_messages })

  def join(messages)
    said = messages.map(&:to_s).compact_blank.uniq
    return said.first.to_s if said.size < 2

    said.map { |message| sentence(message) }.uniq.join(" ")
  end

  def sentence(message) = message.match?(ENDED) ? message : "#{message}."
end
