# frozen_string_literal: true

# One check of the admin "Integrations health" page (an IntegrationHealth check): its title, a coloured level with
# its name, the one-line hint for the reason of its status (with a link to the jobs dashboard when the hint sends the
# admin there), and the facts it read. Times are shown in the app's time zone; a setting reads "set" or "missing",
# never its value.
class IntegrationHealthCheckComponent < ViewComponent::Base
  BADGES = { ok: "text-bg-success", warning: "text-bg-warning", failing: "text-bg-danger",
             off: "text-bg-secondary" }.freeze

  def initialize(check:)
    super()
    @check = check
  end

  private

  def status = @status ||= @check.status

  def scope = "integration_health.#{@check.i18n_key}"

  def level = t("integration_health.levels.#{status.level}")

  def badge_class = BADGES.fetch(status.level)

  def hint = t("#{scope}.#{status.reason}", env: Rails.env)

  def jobs_dashboard? = IntegrationHealth::DASHBOARD_REASONS.include?(status.reason)

  def fact_label(key) = t("integration_health.facts.#{key}")

  def fact_value(value)
    case value
    when true then t("integration_health.values.set")
    when false then t("integration_health.values.missing")
    when nil then t("integration_health.values.none")
    when Time then l(value.in_time_zone, format: :short)
    else value.to_s
    end
  end
end
