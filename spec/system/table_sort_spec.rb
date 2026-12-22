# frozen_string_literal: true

require "rails_helper"

# The sortable headers of the admin announcements table (SortableHeaderComponent and the table-sort controller).
# Each column sorts ascending on its first click and flips on each click after that. Real login, real page JS.
RSpec.describe "Table sort arrows", type: :system do
  let(:admin) { create(:user, :admin) }

  before do
    create(:announcement, :volunteer, description: "Bravo note", created_at: Time.zone.local(2026, 3, 5, 10))
    create(:announcement, :volunteer, description: "charlie note", created_at: Time.zone.local(2025, 12, 1, 9))
    create(:announcement, :volunteer, description: "Alpha note", created_at: Time.zone.local(2026, 1, 20, 14))
    log_in_as(admin, to: admin_announcements_path)
  end

  def descriptions
    all("table.sessions-table tbody tr td:nth-child(2)").map { |cell| cell.text.strip }
  end

  def sort_by(header)
    find("table.sessions-table th", text: header).find("button").click
  end

  it "sorts a text column ascending, ignoring case, then descending on the next click" do
    expect(descriptions).to eq(["charlie note", "Alpha note", "Bravo note"])

    sort_by("Description")
    expect(page).to have_css("table.sessions-table tbody tr:first-child td:nth-child(2)", text: "Alpha note")
    expect(descriptions).to eq(["Alpha note", "Bravo note", "charlie note"])

    sort_by("Description")
    expect(page).to have_css("table.sessions-table tbody tr:first-child td:nth-child(2)", text: "charlie note")
    expect(descriptions).to eq(["charlie note", "Bravo note", "Alpha note"])
  end

  it "sorts a row without a cell in the column as an empty cell" do
    page.execute_script(<<~JS)
      const row = document.createElement("tr");
      row.innerHTML = "<td>short row</td>";
      document.querySelector("table.sessions-table tbody").prepend(row);
    JS
    expect(page).to have_css("table.sessions-table tbody tr:first-child td", text: "short row")

    sort_by("Description")
    expect(page).to have_css("table.sessions-table tbody tr:nth-child(2) td:nth-child(2)", text: "Alpha note")
    expect(descriptions).to eq(["Alpha note", "Bravo note", "charlie note"])

    sort_by("Description")
    expect(page).to have_css("table.sessions-table tbody tr:last-child td", text: "short row")
    expect(descriptions).to eq(["charlie note", "Bravo note", "Alpha note"])
  end

  # The sort is done when the header says so; the rows are read after that.
  def header(text) = find("table.sessions-table th", text: text)

  it "is reached and used with the keyboard, the header saying which way it is sorted" do
    button = header("Description").find("button")
    button.send_keys(:enter)

    expect(page).to have_css("table.sessions-table th[aria-sort='ascending']", text: "Description")
    expect(descriptions).to eq(["Alpha note", "Bravo note", "charlie note"])
    expect(page.evaluate_script("document.activeElement.textContent.trim()")).to eq("Description")

    button.send_keys(:space)
    expect(page).to have_css("table.sessions-table th[aria-sort='descending']", text: "Description")
    expect(descriptions).to eq(["charlie note", "Bravo note", "Alpha note"])

    sort_by("Date Submitted")
    expect(page).to have_css("table.sessions-table th[aria-sort='ascending']", text: "Date Submitted")
    expect(page).to have_css("table.sessions-table th[aria-sort]", count: 1)
    audit_accessibility
  end

  it "puts an accented word beside its plain letter, not after Z" do
    create(:announcement, :volunteer, description: "Élodie note")
    create(:announcement, :volunteer, description: "Zoé note")
    visit admin_announcements_path

    sort_by("Description")
    expect(page).to have_css("table.sessions-table th[aria-sort='ascending']", text: "Description")
    expect(descriptions).to eq(["Alpha note", "Bravo note", "charlie note", "Élodie note", "Zoé note"])
  end

  it "keeps a direction for each column, so a column sorts ascending on its first click" do
    sort_by("Description")
    expect(page).to have_css("table.sessions-table tbody tr:first-child td:nth-child(2)", text: "Alpha note")

    sort_by("Date Submitted")
    expect(page).to have_css("table.sessions-table tbody tr:first-child td:nth-child(2)", text: "charlie note")
    expect(descriptions).to eq(["charlie note", "Alpha note", "Bravo note"])

    sort_by("Date Submitted")
    expect(page).to have_css("table.sessions-table tbody tr:first-child td:nth-child(2)", text: "Bravo note")
    expect(descriptions).to eq(["Bravo note", "Alpha note", "charlie note"])

    sort_by("Description")
    expect(page).to have_css("table.sessions-table tbody tr:first-child td:nth-child(2)", text: "charlie note")
    expect(descriptions).to eq(["charlie note", "Bravo note", "Alpha note"])
  end
end

# A date is shown in the reader's language; a French one is written day first, which the browser cannot read.
RSpec.describe "Table sort arrows on a date column in French", type: :system, skip_bullet: true do
  let(:space) { create(:space) }
  let(:training) { create(:training, spaces: [space]) }
  let(:admin) { create(:user, :admin, space: space) }

  before do
    admin.update_columns(locale: "fr")
    [[2026, 3, 5], [2025, 12, 20], [2026, 1, 12]].each do |day|
      create(:question, trainings: [training], created_at: Time.zone.local(*day, 10))
    end
    log_in_as(admin, to: questions_path)
  end

  def dates = all("table.sessions-table tbody tr td:first-child").map { |cell| cell.text[0, 10] }

  def sort_dates = find("table.sessions-table th", text: "Date").find("button").click

  it "sorts the oldest first, then the newest first" do
    sort_dates
    expect(page).to have_css("table.sessions-table tbody tr:first-child td:first-child", text: "20/12/2025")
    expect(dates).to eq(["20/12/2025", "12/01/2026", "05/03/2026"])

    sort_dates
    expect(page).to have_css("table.sessions-table tbody tr:first-child td:first-child", text: "05/03/2026")
    expect(dates).to eq(["05/03/2026", "12/01/2026", "20/12/2025"])
  end
end

# The admin list's table had no class for its arrows to find, so they did nothing.
RSpec.describe "Sorting the admin training sessions", type: :system, skip_bullet: true do
  let(:space) { create(:space) }
  let(:training) { create(:training, spaces: [space]) }
  let(:admin) { create(:user, :admin, space: space) }

  before do
    %w[Amy Zed].each_with_index do |name, i|
      create(:training_session, user: create(:user, :staff, name: name), training: training, space: space,
                                level: "Beginner", created_at: (i + 1).days.ago)
    end
    log_in_as(admin, to: admin_training_sessions_path)
  end

  def trainers = all("tbody tr td:nth-child(3)").map { |cell| cell.text.strip }

  def sort_trainers = click_button("Trainer")

  it "sorts them by the header used" do
    sort_trainers
    expect(page).to have_css("th[aria-sort='ascending']", text: "Trainer")
    expect(trainers).to eq(%w[Amy Zed])

    sort_trainers
    expect(page).to have_css("th[aria-sort='descending']", text: "Trainer")
    expect(trainers).to eq(%w[Zed Amy])
    audit_accessibility
  end
end

# DataTables sorts this table from its headers; the page adds no arrows of its own.
RSpec.describe "Sorting the proficient project requests", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }

  before do
    %w[zoe amy].each do |name|
      order = create(:order, :completed, user: create(:user, :regular_user, username: name))
      create(:order_item, status: "Waiting for approval", order: order, user_comments: "Done")
    end
    log_in_as(admin, to: requests_proficient_projects_path)
  end

  def users = all("#prof-proj-requests tbody tr td:first-child").map { |cell| cell.text.strip }

  it "sorts them by a header used with the keyboard" do
    expect(page).to have_css(".dt-container #prof-proj-requests thead th", count: 6)

    # DataTables starts on the first column, going up.
    expect(page).to have_css("#prof-proj-requests thead th[aria-sort='ascending']", text: "User")
    expect(users).to eq(%w[amy zoe])

    find("#prof-proj-requests thead th", text: "User", match: :first).find("[role='button']").send_keys(:enter)
    expect(page).to have_css("#prof-proj-requests thead th[aria-sort='descending']", text: "User")
    expect(users).to eq(%w[zoe amy])
  end
end

# A column whose cells all hold numbers (or a numeric sort key) sorts by value: the deposit column of a
# key's history holds "$9.0" and the like, with the number as its sort key.
RSpec.describe "Table sort arrows on a number column", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }
  let(:key) do
    create(:key, :regular_key_type, :held_status, space: create(:space), user: create(:user, :staff), supervisor: admin)
  end

  before do
    [9, 10, 2.5].each_with_index do |amount, i|
      create(:key_transaction, :returned, key: key, user: key.user, deposit_amount: amount,
                                          created_at: Time.zone.local(2026, 1, 3 - i))
    end
    log_in_as(admin, to: admin_key_history_path(key))
  end

  def deposits
    all("table.key-request-history tbody tr td:nth-child(5)").map { |cell| cell.text.strip }
  end

  def sort_deposits
    find("table.key-request-history th", text: "Deposit Amount").find("button").click
  end

  it "sorts the deposit column by value, then the other way on the next click" do
    expect(deposits).to eq(["$9.0", "$10.0", "$2.5"])

    sort_deposits
    expect(page).to have_css("table.key-request-history tbody tr:first-child td:nth-child(5)", text: "$2.5")
    expect(deposits).to eq(["$2.5", "$9.0", "$10.0"])

    sort_deposits
    expect(page).to have_css("table.key-request-history tbody tr:first-child td:nth-child(5)", text: "$10.0")
    expect(deposits).to eq(["$10.0", "$9.0", "$2.5"])
  end
end
