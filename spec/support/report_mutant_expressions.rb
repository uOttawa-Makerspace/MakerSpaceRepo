# frozen_string_literal: true

# The `mutant_expression:` tags of the report specs. For a method a list names,
# only the groups tagged with that list run, so each list holds the public report
# method (which the group's description would otherwise select it for) and the
# private methods that build that report alone. A method no list names falls
# back to the class and selects every group of it, tagged or not.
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
end
