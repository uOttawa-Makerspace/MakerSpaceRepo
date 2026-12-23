# frozen_string_literal: true

# The `mutant_expression:` tags of the report specs. For a method a list names,
# only the groups tagged with that list run, so each list holds the public report
# method (which the group's description would otherwise select it for) and the
# private methods that build that report alone. A method that
# neither a list nor a group's description names falls back to the class and
# selects every group of it, tagged or not.
module ReportMutantExpressions
  def self.of(*methods)
    methods.map { |name| "ReportGenerator.#{name}" }.freeze
  end

  NEW_USERS =
    of(
      :generate_new_users_report,
      :new_users_demographics,
      :new_users_faculties,
      :new_users_departments,
      :new_users_list,
      :new_users_gender_chart,
      :new_users_table,
      :year_row_types,
      :labelled_counts
    )
  TRAININGS = of(:generate_trainings_report, :get_trainings)
  SESSION = of(:generate_training_session_report, :session_summary_rows)
  CERTIFICATIONS =
    of(
      :generate_certifications_report,
      :get_certifications,
      :certification_rows,
      :certification_spaces,
      :certifications_sheet,
      :certification_headings,
      :certification_counts,
      :course_certification_counts
    )
  ATTENDEES =
    of(
      :generate_training_attendees_report,
      :attendees_sheet,
      :attendee_row,
      :attendee_session_cells,
      :attendee_averages,
      :calendar_periods,
      :average_attendees_per_session
    )
  VISITORS =
    of(
      :generate_visitors_report,
      :visits_between,
      :visitors_sheet,
      :visitors_sheet_title,
      :visitor_breakdowns,
      :visit_counts_table,
      :grouped_visits_table,
      :program_label
    )
  KITS = of(:generate_kit_purchased_report, :kit_buyer)
  PRESENT_USERS = of(:generate_space_present_users_report)
  NEW_PROJECTS =
    of(
      :generate_new_projects_report,
      :new_projects_statistics,
      :new_projects_listing,
      :tally_rows_by_name,
      :tally_rows_by_column
    )
end
