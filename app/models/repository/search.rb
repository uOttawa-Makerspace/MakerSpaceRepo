# frozen_string_literal: true

# A search text matched against repositories in English and in French. Each word of the text (letters and digits)
# matches its English or French form (stemmed, accents folded) in the title or description, through the
# search_vector column; the last word also matches as a prefix once it has PREFIX_LENGTH letters, so a word still
# being typed finds its matches. A word that either language ignores (de, la, the) is left out. A title close to the
# whole text (a typo) matches too.
#
# Repositories with every word come first. When they fill less than a page, the repositories with any of the words
# follow them, so a text that mixes languages or names a rare word still finds something. Within that, the most
# relevant come first: title matches above description matches, then the closest title.
class Repository::Search
  PAGE = 12
  PREFIX_LENGTH = 3
  # A long text is cut down before it reaches the database: its first MAX_WORDS words are matched, and its first
  # MAX_TITLE_TEXT characters are compared with titles.
  MAX_WORDS = 20
  MAX_TITLE_TEXT = 200

  # Every word's English and French forms, as tsquery text (empty for a word the language ignores), in order.
  WORD_FORMS = <<~SQL.squish
    SELECT plainto_tsquery('public.english_unaccent', word)::text, plainto_tsquery('public.french_unaccent', word)::text
    FROM unnest(ARRAY[?]::text[]) WITH ORDINALITY AS words(word, position) ORDER BY position
  SQL

  MATCH = "repositories.search_vector @@ ?::tsquery OR repositories.title %> ?"

  RELEVANCE = <<~SQL.squish
    (repositories.search_vector @@ ?::tsquery OR repositories.title %> ?) DESC,
    ts_rank(repositories.search_vector, ?::tsquery) DESC, similarity(repositories.title, ?) DESC,
    repositories.created_at DESC, repositories.id DESC
  SQL

  def initialize(text)
    @text = text
    @title_text = text[0, MAX_TITLE_TEXT]
  end

  # The repositories of scope that match, ordered by relevance after any order scope already has.
  def within(scope)
    every_word = scope.where(MATCH, all_words, @title_text)
    matches = every_word.count(:all) >= PAGE ? every_word : scope.where(MATCH, any_word, @title_text)
    relevance = [Arel.sql(RELEVANCE), all_words, @title_text, any_word, @title_text]
    matches.order(Repository.sanitize_sql_for_order(relevance))
  end

  private

  def all_words = terms.join(" & ").presence
  def any_word = terms.join(" | ").presence

  # One tsquery term per word that both languages keep; the last word matches as a prefix once it is long enough.
  def terms
    @terms ||= words.zip(word_forms).each_with_index.filter_map do |(word, forms), index|
      term(forms, prefix: index == words.size - 1 && word.length >= PREFIX_LENGTH) unless forms.any?(&:empty?)
    end
  end

  # A word's forms, each once, as one tsquery term.
  def term(forms, prefix:)
    forms = forms.map { |form| as_prefix(form) } if prefix
    "(#{forms.uniq.join(' | ')})"
  end

  def words
    @words ||= @text.scan(/[\p{L}\p{N}]+/).first(MAX_WORDS)
  end

  def word_forms
    return [] if words.empty?

    Repository.connection.select_rows(Repository.sanitize_sql_array([WORD_FORMS, words]))
  end

  # Each quoted lexeme of a tsquery text, matching as a prefix.
  def as_prefix(form)
    form.gsub(/'(?:[^']|'')*'/) { |lexeme| "#{lexeme}:*" }
  end
end
