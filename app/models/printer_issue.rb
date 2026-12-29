class PrinterIssue < ApplicationRecord
  include DisplayUser

  belongs_to :printer
  belongs_to :reporter, class_name: "User"
  display_user_for :reporter
  # Ensure uniqueness, at least block duplicate active summaries
  # Might cause problems when reopening a closed issue with the same summary
  # as a currently active issue. AKA when someone sends 'nozzle clogged', closes it,
  # sends another one, then tried to re-send it.
  validates :summary, presence: true #, uniqueness: { scope: :printer, case_sensitive: false, conditions: -> { where(active: true)} }

  # TODO: This should really be a separate table editable by admin/staff
  # NOTE: Rails 7.0 force validates this. When we upgrade to Rails 7.1 try again
  # List of common printer issues, not mandatory to choose from
  # enum :summary, { nozzle_clogged: 'Nozzle clogged',
  #                 extrude_issue: 'Extrude issue',
  #                 bed_issue: 'Bed issue' }, validate: false
  # I wish we had normalization here, that's 7.1+ too

  # Marks the issue as resolved. Safe to repeat. Raises RecordInvalid when the issue itself is invalid.
  def resolve!
    update!(active: false)
  end

  # The issues grouped by the canned summary their summary contains, else "Other".
  def self.group_by_summary(issues)
    issues.group_by { |issue| summaries.values.detect { |s| issue.summary.include? s } || "Other" }
  end

  def self.summaries
    {
      nozzle_clogged: "Nozzle clogged",
      extrude_issue: "Extrude issue",
      bed_issue: "Bed issue"
    }
  end
end
