# frozen_string_literal: true

class ReportGenerator
  require "axlsx"

  # What a sheet or title says for a session that has no space.
  UNKNOWN_SPACE = "Unknown"
  # What a cell says for a session whose training or instructor is missing,
  # or for a user with no gender.
  UNKNOWN = "Unknown"
  # The header of the student number column, which follows every column the
  # user tables have always had. Those columns keep their order and headers
  # for the readers that load them by position: the cell under "Student ID"
  # holds the join date (new users) or the attendee name (attendees).
  STUDENT_NUMBER = "Student number"
  # Every report names and counts people whose account was deleted afterwards,
  # the name marked as on the staff pages.
  #
  # The language of the workbooks' headers. A translated text in a cell is
  # written in it, whatever the language of the person downloading.
  WORKBOOK_LOCALE = :en
  # Cell types: text that people entered is written as text (TEXT), so a
  # value that looks like a number, a date or a formula opens as it was
  # entered; a nil type leaves the cell's type to its value. A label row
  # (LABEL_ROW) has its text in the first cell and counts after it.
  TEXT = :string
  LABEL_ROW = [TEXT].freeze
  # A new users line: the six text columns, then the year of study and the
  # join date as before, and the student number as text.
  NEW_USER_TYPES = ([TEXT] * 6 + [nil, nil, nil, TEXT]).freeze
  # An attendee line (see attendee_row): the date and the empty column keep
  # their own types.
  ATTENDEE_TYPES = [TEXT, TEXT, TEXT, nil, TEXT, TEXT, TEXT, nil, TEXT].freeze
  # A trainings line: every column but the date and the attendee count.
  TRAINING_TYPES = [TEXT, TEXT, TEXT, TEXT, nil, TEXT].freeze
  # A visitors line with a label in the first and the sixth cells (identity
  # and faculty, or department and level), counts between them.
  TWO_LABEL_TYPES = [TEXT, nil, nil, nil, nil, TEXT].freeze
  # region Date Range Reports

  # @param [DateTime] start_date
  # @param [DateTime] end_date
  def self.generate_visitors_report(start_date, end_date)
    spreadsheet = Axlsx::Package.new
    spreadsheet.workbook.use_autowidth = true
    all_visits = visits_between(start_date, end_date)

    (["Report"] + all_visits.map(&:name).uniq).each do |space_name|
      spreadsheet
        .workbook
        .add_worksheet(name: space_name) do |sheet|
          visitors_sheet(sheet, space_name, all_visits, start_date, end_date)
        end
    end

    spreadsheet
      .workbook
      .add_worksheet(name: "Programs") do |sheet|
        visit_counts_table(
          sheet,
          "program",
          all_visits.group_by { |visit| program_label(visit.program) }.sort
        )
      end

    spreadsheet
  end

  # The visits of the range, each with its user's identity, gender, shown
  # faculty and program, and its space's name, oldest visit first: the space
  # sheets and the groups of every table follow the first visit to each.
  def self.visits_between(start_date, end_date)
    LabSession
      .where(created_at: start_date..end_date)
      .order(:id)
      .joins(:user, :space)
      .left_joins(user: :uoeng_profile)
      .select(
        :"users.id",
        User.shown_faculty_sql.as("faculty"),
        :"users.gender",
        :"users.identity",
        :"users.program",
        :"spaces.name"
      )
      .to_a
  end
  private_class_method :visits_between

  # One visitors sheet: the overview of every visit ("Report") or the report
  # for one space. The grouped tables shade every other group grey, the
  # alternation carrying on from the faculty table to the department table.
  def self.visitors_sheet(sheet, space_name, all_visits, start_date, end_date)
    styles = shading_styles(sheet)
    header(sheet, "Visitors", start_date, end_date)
    space_visits = visitors_sheet_title(sheet, space_name, all_visits)
    sheet.add_row # spacing
    visitor_breakdowns(sheet, space_visits)
    sheet.add_row # spacing
    grey = grouped_visits_table(
      sheet, %w[Identity Faculty], space_visits.group_by { |visit| User.identity_label(visit.identity) }, styles, true
    ) { |visits| visits.group_by { |visit| User.faculty_label(visit.faculty) } }
    sheet.add_row # spacing
    grouped_visits_table(
      sheet, %w[Department Level], space_visits.group_by { |visit| get_program_department(visit.program) }, styles, grey
    ) { |visits| visits.group_by { |visit| get_study_level(visit.program) }.sort }
  end
  private_class_method :visitors_sheet

  # Writes the sheet title (and on the overview the visitor totals) and
  # returns the visits the sheet covers.
  def self.visitors_sheet_title(sheet, space_name, all_visits)
    if space_name == "Report"
      title(sheet, "Overview")
      sheet.add_row ["CEED-Wide unique visitors", all_visits.uniq.count]
      sheet.add_row ["CEED-Wide total visitors", all_visits.count]
      return all_visits
    end

    title(sheet, "Report for #{space_name}")
    all_visits.select { |visit| visit["name"] == space_name }
  end
  private_class_method :visitors_sheet_title

  # The identity, gender and faculty tables of a visitors sheet.
  def self.visitor_breakdowns(sheet, visits)
    visit_counts_table(sheet, "Identity", visits.group_by { |visit| User.identity_label(visit["identity"]) })
    sheet.add_row # spacing
    table_header(sheet, %w[Gender Count])
    visits.group_by { |visit| gender_label(visit["gender"]) }.sort.each do |gender, counts|
      sheet.add_row [gender, counts.uniq.count], types: LABEL_ROW
    end
    sheet.add_row # spacing
    visit_counts_table(sheet, "Faculty", visits.group_by { |visit| User.faculty_label(visit.faculty) })
  end
  private_class_method :visitor_breakdowns

  # A gender as the report tables list it: a missing one as Unknown.
  def self.gender_label(gender)
    gender || UNKNOWN
  end
  private_class_method :gender_label

  # A table of distinct users and total visits for each group of visits.
  def self.visit_counts_table(sheet, label, groups)
    table_header(sheet, [label, "Distinct Users", "", "Total Visits"])
    groups.each do |name, visits|
      sheet.add_row [name, visits.uniq.count, "", visits.count], types: LABEL_ROW
    end
  end
  private_class_method :visit_counts_table

  # The row styles of a shaded table, by whether the row is grey.
  def self.shading_styles(sheet)
    plain = sheet.styles.add_style alignment: { vertical: :center }
    grey = sheet.styles.add_style bg_color: "dddddd", alignment: { vertical: :center }
    { true => grey, false => plain }
  end
  private_class_method :shading_styles

  # A two-level table (outer and inner labels): one row per inner group, the
  # outer label's cells merged down the group, and every other group shaded
  # grey starting with grey when grey is true. Returns whether the next group
  # would be grey.
  def self.grouped_visits_table(sheet, (outer, inner), groups, styles, grey)
    table_header(sheet, [outer, "Distinct Users", "", "Total Visits", "", inner])
    groups.each do |label, visits|
      merged_group(sheet) do
        yield(visits).each do |sub_label, counts|
          sheet.add_row [label, counts.uniq.count, "", counts.count, "", sub_label],
                        style: styles[grey],
                        types: TWO_LABEL_TYPES
        end
      end
      grey = !grey
    end
    grey
  end
  private_class_method :grouped_visits_table

  # Merges the first column of the rows the block adds, from the row after
  # the last one before the block down to the last one it added.
  def self.merged_group(sheet)
    start_cell = sheet.rows.last.cells.first.pos
    yield
    end_cell = sheet.rows.last.cells.first.pos
    sheet.merge_cells Axlsx.cell_r(start_cell[0], start_cell[1] + 1) + ":" + Axlsx.cell_r(end_cell[0], end_cell[1])
  end
  private_class_method :merged_group

  # A program as the Programs sheet lists it: without surrounding spaces or
  # leading non-word characters, None when blank.
  def self.program_label(program)
    return "None" if program.nil? || program.empty?

    program.strip.gsub(/^\W+/, "")
  end
  private_class_method :program_label

  # @param [DateTime] start_date
  # @param [DateTime] end_date
  def self.generate_trainings_report(start_date, end_date)
    # TODO: this is wrong, replace it with active queries not raw sql
    trainings = get_trainings(start_date, end_date)

    spreadsheet = Axlsx::Package.new

    spreadsheet
      .workbook
      .add_worksheet(name: "Report") do |sheet|
        dated_title(sheet, "Trainings", start_date, end_date)
        sheet.add_row # spacing

        table_header(sheet, ["Training", "Session Count", "Total Attendees"])

        # trainings[:training_types].each do |_, training_type|
        trainings
          .to_a
          .group_by { |d| d["training_name"] }
          .each do |k, training_type|
            sheet.add_row [
                            k,
                            training_type.count,
                            training_type.sum { |d| d["attendee_count"] }
                          ],
                          types: LABEL_ROW
          end

        sheet.add_row # spacing

        table_header(
          sheet,
          [
            "Training",
            "Level",
            "Course",
            "Instructor",
            "Date",
            "Facility",
            "Attendee Count"
          ]
        )

        trainings.each do |row|
          # training = Training.find(row[:training_id])
          # color =
          #   if training.skill_id.present?
          #     if training.skill.name == "Machine Shop Training"
          #       { bg_color: "ed7d31" }
          #     elsif training.skill.name == "Technology Trainings"
          #       { bg_color: "70ad47" }
          #     elsif training.skill.name == "CEED Trainings"
          #       { bg_color: "ffc000" }
          #     else
          #       {}
          #     end
          #   else
          #     {}
          #   end
          # style = sheet.styles.add_style(color)

          sheet.add_row [
                          row["training_name"],
                          row["training_level"],
                          row["course_name"],
                          DisplayUser.marked(
                            row["instructor_name"],
                            deleted: row["instructor_deleted"],
                            locale: WORKBOOK_LOCALE
                          ),
                          row["date"].in_time_zone.strftime("%Y-%m-%d %H:%M"),
                          row["space_name"],
                          row["attendee_count"]
                        ],
                        types: TRAINING_TYPES # ,
          # style: [style]
        end
      end

    spreadsheet
  end

  # Certifications per space: a sheet for each space (the sessions without one
  # under Unknown), then a total sheet over every space. Each sheet counts the
  # completed sessions and the certificates per training and course:
  #
  # ___________|_______Course 1_______|________Total_________|
  # Training   | Sessions | Certs     | Sessions | Certs     |
  # -----------|----------|-----------|----------|-----------|
  # topic 1    |          |           |          |           |
  # Total      |          |           |          |           |
  def self.generate_certifications_report(start_date, end_date)
    aggregate_data = get_certifications(start_date, end_date)

    spreadsheet = Axlsx::Package.new
    spreadsheet.workbook.use_autowidth = true
    centered_style =
      spreadsheet.workbook.styles.add_style alignment: { horizontal: :center }
    # No cell uses this border style; it stays in the workbook's style table,
    # which keeps the file as it has always been.
    spreadsheet.workbook.styles.add_style border: {
                                            style: :thick,
                                            color: "FF000000",
                                            edges: %i[left right top bottom]
                                          }

    table = {
      courses: aggregate_data.map { |row| row["course"] }.uniq,
      topics: aggregate_data.map { |row| row["name"] }.uniq,
      style: centered_style
    }
    (certification_spaces(aggregate_data) + ["total"]).each do |space|
      label = space || UNKNOWN_SPACE
      rows = certification_rows(aggregate_data, space)
      spreadsheet
        .workbook
        .add_worksheet(name: label) do |sheet|
          certifications_sheet(sheet, label, rows, table, start_date, end_date)
        end
    end
    spreadsheet
  end

  # The certification rows of a space (nil for the sessions without one), or
  # every row for the total sheet.
  def self.certification_rows(aggregate_data, space)
    return aggregate_data.to_a if space == "total"

    aggregate_data.select { |row| row["space_name"] == space }
  end
  private_class_method :certification_rows

  # The spaces of the certification rows, by name descending, the sessions
  # without a space (nil) last.
  def self.certification_spaces(aggregate_data)
    aggregate_data
      .map { |row| row["space_name"] }
      .uniq
      .sort do |a, b|
        if a && b
          a <=> b
        else
          a ? 1 : -1
        end
      end
      .reverse
  end
  private_class_method :certification_spaces

  # One certifications sheet: the title and dates, the course headings, a row
  # per training and the totals row.
  def self.certifications_sheet(sheet, space_label, rows, table, start_date, end_date)
    title(sheet, "Makerepo Certifications report")
    title_string = "Certifications granted in #{space_label}"
    header(sheet, title_string, start_date, end_date)
    sheet.column_widths title_string.length + 2
    certification_headings(sheet, table[:courses], table[:style])

    table[:topics].each do |topic|
      counts = certification_counts(rows.select { |row| row["name"] == topic }, table[:courses])
      sheet.add_row [topic, *counts], style: table[:style], types: LABEL_ROW
    end
    sheet.add_row ["Total", *certification_counts(rows, table[:courses])], style: table[:style]
  end
  private_class_method :certifications_sheet

  # The two heading rows: each course (a blank course is Open) and Total over
  # two merged columns, then the sessions and certificates columns under them.
  def self.certification_headings(sheet, courses, style)
    sheet.add_row [""] + courses.map { |course| [course || "Open", ""] }.flatten + ["Total", ""],
                  style: style,
                  types: TEXT
    # Merging non-existent cells is bad: https://github.com/randym/axlsx/issues/189
    (courses.count + 1).times do |n|
      first = n * 2 + 1
      sheet.merge_cells sheet.rows.last.cells[(first..first + 1)]
    end
    sheet.add_row ["Training"] + ["Completed sessions", "Certs awarded"] * (courses.count + 1),
                  style: style
  end
  private_class_method :certification_headings

  # The completed sessions and certificates of the rows for each course, then
  # their totals over every course.
  def self.certification_counts(rows, courses)
    counts =
      courses.flat_map do |course|
        course_certification_counts(rows.select { |row| row["course"] == course })
      end
    counts + [counts.each_slice(2).sum(&:first), counts.each_slice(2).sum(&:last)]
  end
  private_class_method :certification_counts

  # The completed sessions and certificates of the rows, [0, 0] for none.
  def self.course_certification_counts(rows)
    sums = rows.map { |row| row.values_at("total_sessions", "total_certifications") }.transpose.map(&:sum)
    sums.empty? ? [0, 0] : sums
  end
  private_class_method :course_certification_counts

  def self.get_new_users(start_date, end_date)
    User.including_deleted.where(created_at: start_date..end_date)
  end

  # @param [DateTime] start_date
  # @param [DateTime] end_date
  def self.generate_new_users_report(start_date, end_date)
    users = get_new_users(start_date, end_date)

    # Breakdown by faculty, department (for engineering/non-engineer %), Study level
    spreadsheet = Axlsx::Package.new
    workbook = spreadsheet.workbook
    workbook.add_worksheet(name: "Demographics") do |sheet|
      new_users_demographics(sheet, users, start_date, end_date)
    end
    workbook.add_worksheet(name: "Faculties") do |sheet|
      new_users_faculties(sheet, users, start_date, end_date)
    end
    workbook.add_worksheet(name: "Report") do |sheet|
      new_users_list(sheet, users, start_date, end_date)
    end
    spreadsheet
  end

  # The Demographics sheet: the total, then the users by year of study, level
  # of study and gender.
  def self.new_users_demographics(sheet, users, start_date, end_date)
    header(sheet, "New Users Breakdown", start_date, end_date)

    sheet.add_row ["Total new users", users.count]
    sheet.add_row

    title(sheet, "Year of Study")
    User
      .years_of_study_in_order(users.current_years_of_study.tally)
      .each { |year, count| sheet.add_row [year, count], types: year_row_types(year) }

    sheet.add_row
    title(sheet, "Level of Study")
    push_hash(
      sheet,
      labelled_counts(users.group(:identity).order(:identity).count) { |identity| User.identity_label(identity) }
    )

    sheet.add_row
    title(sheet, "Gender")
    push_hash(sheet, labelled_counts(users.group(:gender).count) { |gender| gender_label(gender) }.sort)
  end
  private_class_method :new_users_demographics

  # The Faculties sheet: the users by faculty, by department and level, and by
  # program, most common first (programs with the same count by name).
  def self.new_users_faculties(sheet, users, start_date, end_date)
    header(sheet, "Users by Faculty, Department", start_date, end_date)
    styles = shading_styles(sheet)

    title(sheet, "By Faculty")
    table_header(sheet, ["Faculty", "New Users"])
    push_hash(sheet, labelled_counts(users.count_by_shown_faculty) { |faculty| User.faculty_label(faculty) })
    sheet.add_row ["Total", users.count]
    sheet.add_row

    # HACK this is literally just a regex count. Try to categorize programs
    # into a relational database, because this is not totally accurate.
    new_users_departments(sheet, users, styles)
    sheet.add_row

    title(sheet, "By program")
    push_hash(
      sheet,
      users
        .group(:program)
        .order(:program)
        .count
        .transform_keys { |program| program == "" ? "Blank - No Program" : program }
        .sort_by.with_index { |(_program, count), index| [-count, index] }
    )

    sheet.column_widths 55
  end
  private_class_method :new_users_faculties

  # The users by department, a row per level of study, the department's cells
  # merged down its rows and every other department shaded grey. Departments
  # and levels follow the first user of each.
  def self.new_users_departments(sheet, users, styles)
    title(sheet, "By Department")
    table_header(sheet, ["Department", "New Users", "", "Level"])
    grey = true
    users
      .order(:id)
      .group_by { |user| get_program_department(user.program) }
      .each do |department, members|
        merged_group(sheet) do
          members
            .group_by { |user| get_study_level(user.program) }
            .each { |level, counts| sheet.add_row [department, counts.count, "", level], style: styles[grey] }
        end
        grey = !grey
      end
  end
  private_class_method :new_users_departments

  # Counts added up under the label the block gives each key, in the order
  # the labels first appear.
  def self.labelled_counts(counts)
    counts.each_with_object(Hash.new(0)) { |(key, count), labelled| labelled[yield(key)] += count }
  end
  private_class_method :labelled_counts

  # The Report sheet: the dates, the gender chart, the users per identity and
  # the list of new users.
  def self.new_users_list(sheet, users, start_date, end_date)
    dated_title(sheet, "New Users", start_date, end_date)
    3.times { sheet.add_row } # spacing

    new_users_gender_chart(sheet, users)
    4.times { sheet.add_row } # spacing

    title(sheet, "Overview")
    push_hash(sheet, users.order(:id).group_by(&:identity).transform_values(&:length))
    sheet.add_row # spacing

    new_users_table(sheet, users)
  end
  private_class_method :new_users_list

  # A pie chart of the new users' genders, Other and Prefer not to specify
  # together.
  def self.new_users_gender_chart(sheet, users)
    data = [
      users.where(gender: "Male").count,
      users.where(gender: "Female").count,
      users.where(gender: "Other").count + users.where(gender: "Prefer not to specify").count
    ]
    labels = ["Male", "Female", "Other/Prefer not to specify"]

    sheet.add_chart(
      Axlsx::Pie3DChart,
      rot_x: 90,
      start_at: "D1",
      end_at: "G13",
      grouping: :stacked,
      show_legend: true,
      title: "Gender of new users"
    ) do |chart|
      chart.add_series data: data, labels: labels, colors: %w[1FC3AA 8624F5 A8A8A8 A8A8A8]
      chart.add_series data: data, labels: labels, colors: %w[FFFF00 FFFF00 FFFF00]
      chart.d_lbls.show_percent = true
      chart.d_lbls.d_lbl_pos = :bestFit
    end
  end
  private_class_method :new_users_gender_chart

  # The list of new users, oldest account first, in the columns it has always
  # had (see STUDENT_NUMBER).
  def self.new_users_table(sheet, users)
    table_header(
      sheet,
      ["Name", "Username", "Email", "Gender", "Identity", "Faculty", "Year of Study", "Student ID", "Joined on",
       STUDENT_NUMBER]
    )

    users.with_shown_faculty.order(:id).each do |user|
      sheet.add_row [
                      person_name(user),
                      user.username,
                      user.email,
                      user.gender,
                      user.identity,
                      user.shown_faculty,
                      user.current_year_of_study,
                      user.created_at.in_time_zone.strftime("%Y-%m-%d %H:%M"),
                      nil,
                      user.student_id
                    ],
                    types: NEW_USER_TYPES
    end
  end
  private_class_method :new_users_table

  # A person's name in a report cell, a deleted account marked; nil for no
  # user.
  def self.person_name(user)
    DisplayUser.marked(user.name, deleted: user.deleted?, locale: WORKBOOK_LOCALE) if user
  end
  private_class_method :person_name

  # One attendee line, starting under the first header (see STUDENT_NUMBER),
  # with the student number in the last column. A missing attendee name,
  # training or instructor shows Unknown in that cell.
  def self.attendee_row(certification)
    user = certification.user
    [
      person_name(user) || UNKNOWN,
      user&.email,
      *attendee_session_cells(certification.training_session),
      nil,
      user&.student_id
    ]
  end

  # The training, date, instructor, course and facility cells of an attendee
  # line.
  def self.attendee_session_cells(session)
    [
      session.training&.name_en || UNKNOWN,
      session.created_at.strftime("%Y-%m-%d %H:%M"),
      person_name(session.user) || UNKNOWN,
      session.course,
      session.space&.name
    ]
  end
  private_class_method :attendee_session_cells
  private_class_method :attendee_row

  def self.generate_training_attendees_report(start_date, end_date)
    certifications =
      Certification
        .includes({ training_session: %i[user training space] }, :user)
        .where(created_at: start_date..end_date)
        .where.not(training_session_id: nil)
        .order(
          "spaces.name",
          "training_sessions.created_at",
          "users_certifications.name"
        )
        .group_by { |item| item.training_session.space&.id or 0 }

    spreadsheet = Axlsx::Package.new

    certifications.each_value do |space_certifications|
      space_name =
        space_certifications[0].training_session.space&.name || UNKNOWN_SPACE
      spreadsheet
        .workbook
        .add_worksheet(name: "Report - #{space_name}") do |sheet|
          attendees_sheet(sheet, space_name, space_certifications, start_date, end_date)
        end
    end

    spreadsheet
  end

  # One space's attendees sheet: the attendee list, then the monthly and
  # weekly averages of attendees per session.
  def self.attendees_sheet(sheet, space_name, certifications, start_date, end_date)
    # No cell uses this style; it stays in the workbook's style table, which
    # keeps the file as it has always been.
    sheet.styles.add_style alignment: { vertical: :center }

    dated_title(sheet, "Training Attendees - #{space_name}", start_date, end_date)
    sheet.add_row # spacing

    table_header(
      sheet,
      ["Student ID", "Name", "Email Address", "Certification Type", "Certification Date", "Instructor", "Course",
       "Facility", STUDENT_NUMBER]
    )
    certifications.each { |certification| sheet.add_row attendee_row(certification), types: ATTENDEE_TYPES }
    sheet.add_row # spacing

    one_decimal = sheet.styles.add_style format_code: "0.0"
    months = calendar_periods(start_date, end_date, :month)
    attendee_averages(sheet, ["Month", "Month average of attendees per sessions"], months, certifications,
                      one_decimal) { |month| month.first.strftime("%B") }
    weeks = calendar_periods(start_date, end_date, :week)
    attendee_averages(sheet, ["Week", "Week average of attendees per sessions"], weeks, certifications,
                      one_decimal) { |week| "#{week.first.strftime("%Y-%m-%d")} to #{week.last.strftime("%Y-%m-%d")}" }
  end
  private_class_method :attendees_sheet

  # A heading row naming each period (as the block names it) and a row of the
  # average attendees per session in each, then a spacing row.
  def self.attendee_averages(sheet, (heading, label), periods, certifications, style)
    table_header(sheet, [heading] + periods.map { |period| yield period })
    sheet.add_row [label] + periods.map { |period| average_attendees_per_session(certifications, period) },
                  style: style
    sheet.add_row # spacing
  end
  private_class_method :attendee_averages

  def self.generate_new_projects_report(start_date, end_date)
    repositories =
      Repository
        .where("created_at" => start_date..end_date)
        .includes(:display_user, :display_users, :categories, :equipments)
        .preload(:categories, :equipments)

    spreadsheet = Axlsx::Package.new
    spreadsheet.workbook.add_worksheet(name: "Statistics") do |sheet|
      new_projects_statistics(sheet, repositories, start_date, end_date)
    end
    spreadsheet.workbook.add_worksheet(name: "Report") do |sheet|
      new_projects_listing(sheet, repositories, start_date, end_date)
    end
    spreadsheet
  end

  # How many projects use each category and piece of equipment (every project has its own
  # category rows, so they are counted by name), then the licence and share type tallies.
  def self.new_projects_statistics(sheet, repositories, start_date, end_date)
    dated_title(sheet, "Various statistics", start_date, end_date)
    sheet.add_row ["Total New Projects", repositories.count]
    sheet.add_row # spacing

    title(sheet, "Categories")
    tally_rows_by_name(sheet, repositories, :categories)
    sheet.add_row

    title(sheet, "Equipment usage")
    tally_rows_by_name(sheet, repositories, :equipments)
    sheet.add_row

    title(sheet, "Licenses")
    tally_rows_by_column(sheet, repositories, :license)
    sheet.add_row
    title(sheet, "Share types")
    tally_rows_by_column(sheet, repositories, :share_type)
  end
  private_class_method :new_projects_statistics

  def self.new_projects_listing(sheet, repositories, start_date, end_date)
    dated_title(sheet, "New Projects", start_date, end_date)
    sheet.add_row # spacing
    table_header(sheet, %w[Title Users URL Categories])

    repositories.each do |repository|
      sheet.add_row [
                      repository.title,
                      repository.display_users.map { |user| person_name(user) }.join(", "),
                      Rails.application.routes.url_helpers.repository_path(
                        id: repository.id,
                        user_username: repository.display_user.username
                      ),
                      repository.categories.map(&:name).join(", ")
                    ],
                    types: TEXT
    end
  end
  private_class_method :new_projects_listing

  # One row per distinct name of the repositories' categories or equipment, then the total
  def self.tally_rows_by_name(sheet, repositories, association)
    counts = repositories.flat_map { |repository| repository.public_send(association).map(&:name) }.tally
    push_hash(sheet, counts)
    sheet.add_row ["Total", counts.values.sum]
  end
  private_class_method :tally_rows_by_name

  # One row per value of the column, with how many repositories have it, then the total
  def self.tally_rows_by_column(sheet, repositories, column)
    counts = repositories.group(column).count
    push_hash(sheet, counts)
    sheet.add_row ["Total", counts.values.sum]
  end
  private_class_method :tally_rows_by_column

  # The type, location, date and instructor lines of a single session
  # workbook. A missing training, space or instructor shows Unknown.
  def self.session_summary_rows(session)
    [
      ["Training Type", session.training&.name_en || UNKNOWN],
      ["Location", session.space&.name || UNKNOWN_SPACE],
      ["Date", session.created_at.strftime("%Y-%m-%d %H:%M")],
      ["Instructor", person_name(session.user) || UNKNOWN]
    ]
  end
  private_class_method :session_summary_rows

  def self.generate_training_session_report(id)
    session =
      TrainingSession.includes(:user, :display_users, :space, :training).find(id)

    spreadsheet = Axlsx::Package.new

    spreadsheet
      .workbook
      .add_worksheet(name: "Report") do |sheet|
        title(sheet, "Training Session")

        session_summary_rows(session).each do |row|
          sheet.add_row row, types: TEXT
        end
        sheet.add_row ["Course", session.course], types: TEXT
        sheet.add_row ["Number of Trainees", session.display_users.length]

        sheet.add_row # spacing

        table_header(sheet, %w[Name Email])

        # The session's own trainer can download this workbook, and a deleted
        # account's profile is for admins only: no email for one.
        session.display_users.each do |student|
          sheet.add_row [person_name(student), (student.email unless student.deleted?)], types: TEXT
        end
      end

    spreadsheet
  end

  def self.generate_space_present_users_report(id)
    now = Time.current
    lab_sessions =
      LabSession
        .includes(:user)
        .joins(:user)
        .where("space_id" => id)
        .where("sign_in_time < ?", now)
        .active_at(now)

    spreadsheet = Axlsx::Package.new

    spreadsheet
      .workbook
      .add_worksheet(name: "Report") do |sheet|
        title(sheet, "Present Users")

        sheet.add_row ["Date", now.strftime("%Y-%m-%d %H:%M:%S")]

        sheet.add_row # spacing

        table_header(sheet, %w[Name Email])

        lab_sessions.each do |lab_session|
          sheet.add_row [person_name(lab_session.user), lab_session.user.email],
                        types: TEXT
        end
      end

    spreadsheet
  end

  def self.generate_peak_hours_report(start_date, end_date)
    ls = LabSession.arel_table
    # One row per day from the From date to the To date; the visits counted are
    # those of these whole days in the application time zone, so every hour
    # column comes from a visit on one of the rows.
    days = start_date.to_date..end_date.to_date

    result =
      ActiveRecord::Base.connection.exec_query(
        ls
          .project(
            ls["sign_in_time"].extract("YEAR").as("year"),
            ls["sign_in_time"].extract("MONTH").as("month"),
            ls["sign_in_time"].extract("DAY").as("day"),
            ls["sign_in_time"].extract("HOUR").as("hour"),
            Arel.star.count.as("total_visits")
          )
          .from(ls)
          .where(
            ls["sign_in_time"].between(
              days.begin.beginning_of_day..days.end.end_of_day
            )
          )
          .group("year", "month", "day", "hour")
          .to_sql
      )

    # The database stores UTC hours; each one is counted under its hour in the
    # application time zone, so the two UTC hours that fall in the repeated
    # hour when daylight saving time ends add up.
    visits_by_hour = Hash.new(0)
    result.each do |row|
      at =
        Time.utc(
          row["year"].to_i,
          row["month"].to_i,
          row["day"].to_i,
          row["hour"].to_i
        ).in_time_zone
      visits_by_hour[[at.to_date, at.hour]] += row["total_visits"].to_i
    end
    hours = visits_by_hour.keys.map(&:last)
    hour_columns = hours.empty? ? [] : (hours.min..hours.max).to_a

    spreadsheet = Axlsx::Package.new

    spreadsheet.workbook.add_worksheet do |sheet|
      dated_title(sheet, "Visitors by Hour", start_date, end_date)
      sheet.add_row # spacing

      header = ["Date"]

      hour_columns.each { |hour| header << "%02i:00" % hour }

      table_header(sheet, header)

      days.each do |date|
        row = [date.strftime("%Y-%m-%d")]

        hour_columns.each { |hour| row << visits_by_hour[[date, hour]] }

        sheet.add_row row
      end
    end

    spreadsheet
  end

  def self.generate_kit_purchased_report(start_date, end_date)
    kits =
      ProjectKit
        .includes(:proficient_project, :display_user)
        .where("created_at" => start_date..end_date)

    spreadsheet = Axlsx::Package.new

    spreadsheet
      .workbook
      .add_worksheet(name: "Report") do |sheet|
        dated_title(sheet, "Purchased kits", start_date, end_date)
        sheet.add_row # spacing

        table_header(sheet, ["Kit name", "User", "Date", "Delivery Status"])

        kits.each do |kit|
          status = kit.delivered? ? "Delivered" : "Not yet delivered"
          sheet.add_row [
                          kit.proficient_project.title,
                          person_name(kit.display_user),
                          kit.created_at,
                          status
                        ],
                        types: [TEXT, TEXT]
        end
      end

    spreadsheet
  end

  # @param [DateTime] start_date
  # @param [DateTime] end_date
  def self.get_trainings(start_date, end_date)
    t = Training.arel_table
    ts = TrainingSession.arel_table
    u = User.arel_table
    uu = User.arel_table.alias("trainers")
    s = Space.arel_table

    # NOTE: I commented out the whole trainer stuff because that was disappearing some sessions
    # FIXME add trainer names
    query =
      TrainingSession
        .select(
          [
            t[:id].minimum.as("training_id"),
            t[:name].minimum.as("training_name"),
            ts[:level].minimum.as("training_level"),
            ts[:course].minimum.as("course_name"),
            uu[:name].minimum.as("instructor_name"),
            Arel.sql("bool_or(trainers.deleted)").as("instructor_deleted"),
            ts[:created_at].minimum.as("date"),
            s[:name].minimum.as("space_name"),
            u[:id].count.as("attendee_count")
          ]
        )
        .where(ts[:created_at].between(start_date..end_date))
        .joins(
          ts.join(t).on(t[:id].eq(ts[:training_id])).join_sources
        ) # training type
        # NOTE LEFT JOIN because some sessions aren't showing up otherwise
        .joins(
          "LEFT JOIN training_sessions_users ON training_sessions_users.training_session_id=training_sessions.id"
        )
        .joins("LEFT JOIN users ON users.id=training_sessions_users.user_id")
        .joins(
          ts.join(uu).on(uu[:id].eq(ts[:user_id])).join_sources
        ) # join trainers
        .joins(
          "LEFT JOIN spaces ON spaces.id=training_sessions.space_id"
        ) # some don't have space id?
        .group(ts[:id])
        # Oldest first. reorder: the model's default order is by last change.
        .reorder(ts[:created_at].minimum, ts[:id])
        .to_sql

    ActiveRecord::Base.connection.exec_query(query)
  end

  # @param [DateTime] start_date
  # @param [DateTime] end_date
  def self.get_certifications(start_date, end_date)
    c = Certification.arel_table
    ts = TrainingSession.arel_table
    t = Training.arel_table
    s = Space.arel_table

    # FIXME: please, if anyone else touches this again, replace it with active record functions instead
    # I'm not sure what this is called, I can't find any docs and uses Arel which is private API
    # except for https://api.rubyonrails.org/classes/ActiveRecord/QueryMethods.html
    ActiveRecord::Base.connection.exec_query(
      Certification
        .select(
          [
            t["name"].minimum.as("name"), # training subject
            s["name"].minimum.as("space_name"), # space name
            ts["course"], # associated course
            c["training_session_id"].count(:distinct).as("total_sessions"), # number sessions
            Arel.star.count.as("total_certifications") #  active certs
          ]
        )
        .joins(
          c.join(ts).on(c["training_session_id"].eq(ts["id"])).join_sources
        )
        .joins(ts.join(t).on(ts["training_id"].eq(t["id"])).join_sources)
        # .joins(ts.join(s).on(ts["space_id"].eq(s["id"])).join_sources)
        # HACK you can't chain left_joins for some reason, https://github.com/rails/rails/issues/34332
        # so this is a manual left join string, because some training sessions don't have a space id attached?
        # and this causes some certs to be left out. Try Winter 2024 for an example.
        .joins("LEFT JOIN spaces on spaces.id=training_sessions.space_id")
        .where(ts["created_at"].between(start_date..end_date))
        .group(t["id"], s["id"], ts["course"])
        .order("name", "course", "space_name")
        .to_sql
    )
  end

  # endregion

  # region Axlsx helpers
  # @param [Axlsx::Worksheet] worksheet
  # @param [String] title
  def self.title(worksheet, title)
    worksheet.add_row [title, ""], b: true, u: :single
  end

  # @param [Axlsx::Worksheet] worksheet
  # @param [Array<String>] headers
  def self.table_header(worksheet, headers)
    header_row = worksheet.add_row headers, b: true
    worksheet.add_border header_row.cells.first.reference + ":" +
                           header_row.cells.last.reference,
                         { style: :thick, color: "00000000", edges: [:bottom] }
  end

  # The title row, then the From and To rows; returns the title and To rows.
  def self.dated_title(worksheet, title, start_date, end_date)
    top_row = self.title(worksheet, title)
    worksheet.add_row ["From", start_date.strftime("%Y-%m-%d")]
    [top_row, worksheet.add_row(["To", end_date.strftime("%Y-%m-%d")])]
  end

  # The dated title with a border around it, then a spacing row.
  # @param [Axlsx::Worksheet] worksheet
  # @param [String] title
  # @param [DateTime] start_date
  # @param [DateTime] end_date
  def self.header(worksheet, title, start_date, end_date)
    top_row, bottom_row = dated_title(worksheet, title, start_date, end_date)
    worksheet.add_border top_row.cells.first.reference + ":" +
                           bottom_row.cells.last.reference
    worksheet.add_row # spacing
  end

  # A Year of Study line: a numbered year stays a number, any other value
  # (Alumni, N/A, Unknown or other text) is a text label.
  def self.year_row_types(year)
    year.is_a?(Integer) ? nil : LABEL_ROW
  end
  private_class_method :year_row_types

  def self.push_hash(sheet, hash)
    hash.each { |key, value| sheet.add_row [key, value], types: LABEL_ROW }
  end

  # The calendar months or weeks (unit :month or :week) that overlap the
  # range, the partial ones at either end included, each as the range from
  # its first to its last instant, in the application time zone.
  def self.calendar_periods(start_date, end_date, unit)
    (start_date.in_time_zone.to_date..end_date.in_time_zone.to_date)
      .map { |day| day.public_send(:"beginning_of_#{unit}").in_time_zone }
      .uniq
      .map { |first| first..first.public_send(:"end_of_#{unit}") }
  end

  # Certificates per session among the certificates created in the period,
  # rounded to one decimal place (0.0 when there are none).
  def self.average_attendees_per_session(certifications, period)
    in_period =
      certifications.select { |cert| period.cover?(cert.created_at) }
    sessions = in_period.map(&:training_session_id).uniq.count
    sessions.zero? ? 0.0 : in_period.count.fdiv(sessions).round(1)
  end

  # Returns which engineering department a program belongs to
  def self.get_program_department(program)
    # HACK: Department list, this is hardcoded because we have no
    # structured way to describe them
    # Chemical/Bio, Civil, Mech, Elec, Innovation?
    case program
    when /Mechanical/
      "Mechanical"
    when /(Electrical|Computer|Software) Engineering/
      "EECS"
    when /Computer Science/
      "EECS"
    when /Civil/
      "Civil"
    when /Chemical|Biotechnology|Biomedical/
      "Chemical & Biological"
    else
      "Other Departments"
    end
    # /(Mechanical|Electrical|Chemical|Civil|Software|Computer) Engineering/
    #   .match(program)
    #   &.captures
    #   &.first or
    #   (program&.include? "Computer Science" and "Computer Science") or # Engineering category # CompSci Category
    #   "Non Engineering"
  end

  def self.get_study_level(program)
    if program =~ /BASc|(?<!M)BA|BSc|Bachel|BSocSc/
      "Bachelors"
    elsif program =~ /Mast/
      "Masters"
    elsif program =~ /PhD|Doctor/
      "Doctorate"
    else
      "None"
    end
  end

  # endregion
end
