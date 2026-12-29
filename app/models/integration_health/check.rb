# frozen_string_literal: true

module IntegrationHealth
  # What every check shares: its title, translated from its i18n_key.
  module Check
    def title = I18n.t("integration_health.#{i18n_key}.title")
  end
end
