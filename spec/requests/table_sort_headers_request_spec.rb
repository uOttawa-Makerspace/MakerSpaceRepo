# frozen_string_literal: true

require "rails_helper"

# Which columns of which table can be sorted, page by page: the header's words and the position of the column
# the arrow sorts. A header that is not listed cannot be sorted.
RSpec.describe "Sortable column headers", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:space) { create(:space, name: "Makerspace") }
  let(:training) { create(:training, spaces: [space]) }
  let!(:admin) { create(:user, :admin, space: space) }

  before { log_in!(admin) }

  # { header's words => column sorted } of each table that has a sortable column, in page order.
  def sortable_columns
    expect(response).to have_http_status(:ok)
    response.parsed_body.css("table").filter_map { |table| sortable_headers(table).presence }
  end

  def sortable_headers(table)
    table.css("thead th").each_with_index.with_object({}) do |(header, position), columns|
      column = sorted_column(header, position)
      columns[header.text.squish] = column if column
    end
  end

  # A header's button sorts the column it stands in, in a table that has the controller. An arrow names its column.
  def sorted_column(header, position)
    arrow = header.at_css("span[onclick^='sortTable']")
    return arrow["onclick"][/, (\d+)/, 1].to_i if arrow

    button = header.at_css("button[data-action='table-sort#sort']")
    position if button && header.ancestors("[data-controller~='table-sort']").any?
  end

  def columns(names, from: 0) = names.each_with_index.to_h { |name, i| [name, i + from] }

  it "sorts the columns of the admin announcements" do
    create(:announcement, :volunteer)
    get admin_announcements_path

    expect(sortable_columns).to eq([columns(["Date Submitted", "Description", "Public", "Active?", "Created By",
                                             "Dismissed By"])])
  end

  it "sorts the columns of the volunteers' announcements" do
    staff = create(:user, :staff, space: space)
    Program.create!(user: staff, program_type: Program::VOLUNTEER)
    log_in!(staff)
    create(:announcement, :volunteer)
    get announcements_path

    expect(sortable_columns).to eq([columns(["Date Submitted", "Description", "Public", "Active?", "Created By"])])
  end

  it "sorts the columns of the three tables of key requests" do
    get requests_admin_keys_path

    headers = columns(["User", "Space", "Supervisor", "Email", "Student/Employee #", "Phone Number",
                       "Emergency Contact", "Certifications"])
    expect(sortable_columns).to eq([headers] * 3)
  end

  it "sorts the columns of the key transaction tables and of a key's history" do
    headers = columns(["Key", "User", "Supervisor", "Key given on", "Deposit Amount", "Return Date",
                       "Deposit Return Date"])
    get admin_key_transactions_path
    expect(sortable_columns).to eq([headers] * 4)

    get admin_key_history_path(create(:key, :regular_key_type, space: space, supervisor: admin))
    expect(sortable_columns).to eq([headers])
  end

  it "sorts the columns of the admin training sessions" do
    get admin_training_sessions_path

    expect(sortable_columns).to eq([columns(%w[Date Training Trainer Course Status Users])])
  end

  it "sorts the columns of a staff member's training sessions" do
    get staff_training_sessions_path

    expect(sortable_columns).to eq([columns(%w[Date Training Trainer Space Course Status Users])])
  end

  it "sorts the columns of the users to start a training session with, after the tick boxes" do
    get new_staff_training_session_path

    expect(sortable_columns).to eq([columns(["Name", "Email", "Signed In", "Certifications"], from: 1)])
  end

  it "sorts the columns of both user tables of a training session, after the button column" do
    session = create(:training_session, user: admin, space: space, training: training, level: "Beginner")
    get staff_training_session_path(session)

    expect(sortable_columns)
      .to eq([columns(["Name", "Email", "Certifications", "Exam Status", "Training's Cert."], from: 1),
              columns(%w[Name Email Certifications], from: 1)])
  end

  it "sorts the columns of a proficient project session" do
    get staff_proficient_project_session_path(create(:proficient_project_session, level: "Beginner"))

    expect(sortable_columns)
      .to eq([columns(["Earner", "Earner Email", "Admin", "Admin Email", "Badge Awarded"])])
  end

  it "sorts the columns of the exam questions" do
    create(:question, trainings: [training])
    get questions_path

    expect(sortable_columns).to eq([columns(["Date Submitted", "Category", "Level", "Description", "Created by"])])
  end

  # DataTables builds that table and sorts it from its headers, over every request and not only the rows shown.
  it "leaves the sorting of the proficient project requests to DataTables" do
    order = create(:order, :completed, user: create(:user, :regular_user))
    create(:order_item, status: "Waiting for approval", order: order)
    get requests_proficient_projects_path

    expect(sortable_columns).to eq([])
    expect(response.parsed_body.css("table#prof-proj-requests thead th").map { |th| th.text.squish })
      .to eq(["User", "Title", "Submission Date", "User Comments", "Attached Files", "Actions"])
  end

  it "sorts the columns of each printer model's usage" do
    %i[UM2P RPL2].each { |model| create(:printer, printer_type: create(:printer_type, model)) }
    get staff_printers_updates_printers_path

    expect(sortable_columns).to eq([columns(["Printer Number", "User", "Time", "In Use", "Maintainance"])] * 2)
  end

  # A date cell is shown in the reader's language, or as a time ago: its sort key is the date itself, so the rows
  # sort the same whatever is shown.
  describe "the sort key of a date cell" do
    let(:time) { Time.zone.local(2026, 3, 5, 10, 30) }
    let(:key) { "2026-03-05T15:30:00Z" }

    def sort_keys(column)
      expect(response).to have_http_status(:ok)
      response.parsed_body.css("table tbody tr td:nth-child(#{column})").map { |cell| cell["data-sort-as"] }
    end

    it "is the date of an announcement, for an admin and for a volunteer" do
      create(:announcement, :volunteer, created_at: time)
      get admin_announcements_path
      expect(sort_keys(1)).to eq([key])

      staff = create(:user, :staff, space: space)
      Program.create!(user: staff, program_type: Program::VOLUNTEER)
      log_in!(staff)
      get announcements_path
      expect(sort_keys(1)).to eq([key])
    end

    it "is the date of a training session, in both lists" do
      create(:training_session, user: admin, space: space, training: training, level: "Beginner", created_at: time)
      get admin_training_sessions_path, params: { date_range: "all", locale: "fr" }
      expect(sort_keys(1)).to eq([key])

      get staff_training_sessions_path
      expect(sort_keys(1)).to eq([key])
    end

    it "is the date of a question, in French too" do
      create(:question, trainings: [training], created_at: time)
      get questions_path, params: { locale: "fr" }

      expect(sort_keys(1)).to eq([key])
    end

    it "is the time of signing in, where the cell says how long ago that was" do
      travel_to(time + 1.hour) do
        log_in!(admin)
        create(:lab_session, user: create(:user, :regular_user), space: space, sign_in_time: time,
                             sign_out_time: time + 3.hours)
        get new_staff_training_session_path

        expect(sort_keys(4)).to eq([key])
      end
    end

    it "is the time a printer was taken, and nothing for a free printer" do
      printer_type = create(:printer_type, :UM2P)
      taken = create(:printer, printer_type: printer_type, number: "01")
      create(:printer, printer_type: printer_type, number: "02")
      create(:printer_session, printer: taken, user: create(:user, :regular_user), in_use: true, created_at: time)
      get staff_printers_updates_printers_path

      expect(sort_keys(3)).to eq([key, nil])
    end
  end
end
