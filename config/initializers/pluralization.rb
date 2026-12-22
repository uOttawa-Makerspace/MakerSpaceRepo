# frozen_string_literal: true

# Lets a language give its own plural rule (config/locales/pluralization.rb).
I18n::Backend::Simple.include(I18n::Backend::Pluralization)
