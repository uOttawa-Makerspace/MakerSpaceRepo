# frozen_string_literal: true

# Which of a French text's plural forms a count takes (config/initializers/pluralization.rb turns the rules
# on). French treats zero like one, "0 proposition", where the default rule takes the plural: this is the
# CLDR rule.
{
  # English has no rule of its own. The entry says so with false, which keeps the default rule: with no entry at
  # all, looking the rule up raises where missing translations raise (development and test).
  en: { i18n: { plural: { rule: false } } },
  fr: {
    i18n: {
      plural: {
        keys: %i[one other],
        rule: ->(count) { count.abs < 2 ? :one : :other }
      }
    }
  }
}
