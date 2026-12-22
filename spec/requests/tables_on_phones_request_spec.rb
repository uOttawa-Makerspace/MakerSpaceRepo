# frozen_string_literal: true

require "rails_helper"

# The data tables of the admin and staff lists are drawn by TableComponent, which keeps a wide table inside its own
# box on a phone. Each page is checked for the box, the table's name and the hooks its scripts look the table up by.
RSpec.describe "Tables that scroll in their own box", type: :request do
  let(:space) { create(:space, name: "Makerspace") }
  let(:training) { create(:training, spaces: [space]) }
  let!(:admin) { create(:user, :admin) }

  before { log_in!(admin) }

  # [name, the table's selector] of each boxed table of the page, in page order.
  def boxed_tables
    response.parsed_body.css("div.table-scroll[data-controller='table-scroll']").map do |box|
      [box["data-table-scroll-name-value"], box.at_css("> table")]
    end
  end

  def expect_boxed(*expected)
    expect(response).to have_http_status(:ok)
    expect(boxed_tables.map(&:first)).to eq(expected.map(&:first))
    expect_tables(expected.map(&:last))
  end

  def expect_tables(selectors)
    boxed_tables.map(&:last).zip(selectors).each { |table, selector| expect(table.matches?(selector)).to be(true) }
  end

  it "boxes the membership tiers" do
    create(:membership_tier)
    get admin_memberships_path

    expect_boxed(["Membership Tiers", "table.table-striped"])
    expect(response.parsed_body.css("h1.mb-4 + div.table-scroll").size).to eq(1)
  end

  it "boxes the five tables of a space" do
    get edit_admin_space_path(space)

    expect_boxed(["Space Managers", "table.text-center"],
                 ["Makerspace RFID Readers", "table.text-center"],
                 ["Unassociated RFID Readers", "table.text-center"],
                 ["Recently seen unregistered readers", "table.text-center"],
                 ["Makerspace Trainings", "table.text-center"])
  end

  it "boxes the training sessions of the admin area" do
    get admin_training_sessions_path

    expect_boxed(["Training sessions", "table.text-center"])
    expect(response.parsed_body.css("div.mt-3 > div.table-scroll").size).to eq(1)
  end

  it "boxes the trainings, keeping the id DataTables is started on" do
    get admin_trainings_path

    expect_boxed(["Trainings", "table#trainings-table"])
  end

  it "boxes the users of the admin area, with their cells boxed" do
    get admin_users_path

    expect_boxed(["Users", "table#admin-index.admin-table"])
  end

  it "boxes the admins, staff and volunteers of the role page, each heading outside its table" do
    get manage_roles_admin_users_path

    expect_boxed(["Admins on Makerepo", "table#admin_table"], ["Staff on Makerepo", "table#staff_table"],
                 ["Volunteers on Makerepo", "table"])
    expect(response.parsed_body.css("table h3")).to be_empty
  end

  it "boxes the change history, the first component built on the table" do
    AdminChange.create!(subject: create(:user, :regular_user), actor: admin, action: "account_locked", details: {},
                        occurred_at: Time.current)
    get admin_admin_changes_path

    expect_boxed(["Recorded changes", "table.admin-table"])
  end

  it "boxes the printer models" do
    get printer_types_path

    expect_boxed(["Printer models", "table"])
  end

  it "boxes each printer model's usage, keeping the class it is sorted by" do
    %i[UM2P RPL2].each { |model| create(:printer, printer_type: create(:printer_type, model)) }
    get staff_printers_updates_printers_path

    expect_boxed(["Replicator 2 printers", "table.table-0"], ["Ultimaker 2+ printers", "table.table-1"])
  end

  it "boxes the staff list of training sessions, keeping the class it is sorted by" do
    get staff_training_sessions_path

    expect_boxed(["Training sessions", "table.sessions-table.text-center"])
  end

  it "boxes the users to start a training session with" do
    admin.update!(space: space)
    get new_staff_training_session_path

    expect_boxed(["Users inside Makerspace", "table#staff-users-table.staff-table"])
    expect(response.parsed_body.css("table h3")).to be_empty
  end

  it "boxes both user lists of a training session" do
    session = create(:training_session, user: admin, space: space, training: training, level: "Beginner")
    get staff_training_session_path(session)

    expect_boxed(["Users in this training session", "table.training-session-users-table"],
                 ["Users inside Makerspace", "table.space-users-table"])
  end

  it "names the boxes in French for a French reader" do
    create(:membership_tier)
    get printer_types_path, params: { locale: "fr" }

    expect_boxed(["Modèles d'imprimante", "table"])
  end
end
