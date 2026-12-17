# frozen_string_literal: true

# Free-text filter for lists: one implementation of "contains this text" so every search treats the
# term the same way. The term is stripped, ignores case and accents, and the LIKE wildcards % and _
# match literally. A blank term matches everything.
#
#   User.matching_text("jose", :name, :username)
#   Certification.joins(:user).matching_text("lathe", "users.name", "trainings.name_en")
#
# Columns are named by the caller (symbols, or "table.column" for joined tables), never by a user.
module SearchableByText
  extend ActiveSupport::Concern

  class_methods do
    def matching_text(term, *columns)
      term = term.to_s.strip
      return all if term.blank?

      where(text_match_sql(columns), term: "%#{sanitize_sql_like(term)}%")
    end

    # SQL that is true for a row whose column contains the text, by the same rule as matching_text, for
    # ordering by it (a ranking that agrees with what was found). Not for a blank term.
    def text_contains_sql(column, term)
      sanitize_sql_array([text_contains_template(column, "?"), "%#{sanitize_sql_like(term.to_s.strip)}%"])
    end

    private

    def text_match_sql(columns)
      columns.map { |column| text_contains_template(column, ":term") }.join(" OR ")
    end

    def text_contains_template(column, term_placeholder)
      "LOWER(UNACCENT(#{connection.quote_table_name(column)})) LIKE LOWER(UNACCENT(#{term_placeholder}))"
    end
  end
end
