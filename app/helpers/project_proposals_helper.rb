# frozen_string_literal: true

module ProjectProposalsHelper
  # The locale key of each value the form stores for client type, client interest and project type.
  STORED_VALUE_KEYS = {
    "Organization / Organisation" => "organisation",
    "Individual / Individuel" => "individual",
    "Low / Faible" => "low",
    "Medium / Moyen" => "medium",
    "High / Élevé" => "high",
    "General" => "general",
    "Spécifique au client / Client Specific" => "client_specific",
    "N/A | S/O" => "not_applicable",
    "S/O | N/A" => "not_applicable_reversed"
  }.freeze

  # How a stored value is shown in the reader's language; any other value is shown as stored.
  def proposal_value_label(value)
    key = STORED_VALUE_KEYS[value]
    key ? t("project_proposal.stored_values.#{key}") : value
  end

  def find_project_join(user_id, project_proposal_id)
    ProjectJoin.where(
      user_id: user_id,
      project_proposal_id: project_proposal_id
    ).last
  end
end
