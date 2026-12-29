# frozen_string_literal: true

require "rails_helper"

# The staff pages of a training session list and count the trainees whose account was deleted afterwards, marked and
# without a profile link, an email or a button. What the pages send and write stays with live accounts.
RSpec.describe "Training session pages with a deleted trainee",
               :aggregate_failures,
               type: :request,
               mutant_expression: ["Staff::TrainingSessionsController*",
                                   "Admin::TrainingSessionsController#index",
                                   "TrainingSession#holder_ids"] do
  let(:space) { create(:space) }
  let(:training) { create(:training, name_en: "Laser", spaces: [space]) }
  let(:trainer) { create(:user, :staff, name: "Tina Trainer", space_id: space.id) }
  let(:live) { create(:user, :regular_user, name: "Lena Live", username: "lenalive", email: "lena.live@uottawa.ca") }
  let(:gone) { create(:user, :regular_user, name: "Gus Gone", username: "gusgone", email: "gus.gone@uottawa.ca") }
  let(:record) { session_of(live, gone) }
  let(:only_gone) { session_of(gone) }

  def session_of(*trainees)
    create(:training_session, user: trainer, training: training, space: space, level: "Beginner").tap do |session|
      session.users = trainees
    end
  end

  def delete_account!(user) = user.update_columns(deleted: true)

  def page = Nokogiri::HTML(response.body)

  def trainee_links = page.css("a").map { |link| link["href"].to_s }.grep(/gusgone/)

  describe "the order of the trainees" do
    # Created, enrolled and named in different orders; the sorted list is the one expected below.
    let(:names) { ["zed Zimmer", "Frank Moss", "Same Name", "amy Adams", "Éric Dupont", "Same Name", "dana Fox"] }
    let(:trainees) do
      names.map.with_index { |name, i| create(:user, :regular_user, name:, username: "trainee#{i}") }
    end
    let(:sorted) do
      ["amy Adams", "dana Fox", "Éric Dupont", "Frank Moss (deleted account)", "Same Name", "Same Name", "zed Zimmer"]
    end
    let(:record) { session_of(*trainees.reverse) }

    before do
      record
      delete_account!(trainees[1])
      log_in!(trainer)
    end

    it "sorts the session page by name, two of one name by account age" do
      get staff_training_session_path(record)

      rows = page.css("#training-session-users-table td.user-name")
      expect(rows.map { |cell| cell.text.squish }).to eq(sorted)
      links = rows.filter_map { |cell| cell.at_css("a")&.[]("href") }
      expect(links.grep(/trainee[25]\z/)).to eq([user_path("trainee2"), user_path("trainee5")])
    end

    it "sorts the admin overview the same way" do
      log_in!(create(:user, :admin))

      get admin_training_sessions_path

      expect(page.css("td .clickable-username").map { |name| name.text.squish }).to eq(sorted)
    end

    it "sorts the small list of the overview the same way" do
      get staff_training_sessions_path

      expect(page.css("td.users-cell .clickable-username").map { |name| name.text.squish }).to eq(sorted)
    end
  end

  describe "the trainer's session list" do
    before do
      record
      only_gone
      delete_account!(gone)
      log_in!(trainer)
      get staff_training_sessions_path
    end

    def cell(session)
      visit = staff_training_session_path(session)
      page.css("tbody tr").find { |row| row.at_css("a[href='#{visit}']") }.at_css("td.users-cell")
    end

    def names(session) = cell(session).css(".clickable-username").map { |name| name.text.squish }

    it "counts and names a deleted trainee, without a profile link or an email" do
      expect(cell(record)["data-sort-as"]).to eq("2")
      expect(cell(record).at_css(".count-holder").children.first.text.strip).to eq("2")
      expect(names(record)).to contain_exactly("Lena Live", "Gus Gone (deleted account)")
      expect(cell(record).css("a").map { |link| link["href"] }).to eq([user_path("lenalive")])
      expect(cell(only_gone)["data-sort-as"]).to eq("1")
      expect(names(only_gone)).to eq(["Gus Gone (deleted account)"])
      expect(response.body).not_to include("gus.gone@uottawa.ca")
    end

    it "leaves the JSON with the live accounts only" do
      get staff_training_sessions_path(format: :json)

      listed = response.parsed_body.to_h { |session| [session["id"], session["users"].pluck("username")] }
      expect(listed).to eq(record.id => ["lenalive"], only_gone.id => [])
    end
  end

  describe "the session page", mutant_expression: "Staff::TrainingSessionsController#show" do
    before do
      record
      Certification.create!(user: gone, training_session: record, level: "Beginner")
      create(:proficient_project_session, certification: Certification.create!(user: gone, level: "Beginner"))
      [live, gone].each do |user|
        create(:exam, user: user, training_session: record, status: "failed", expired_at: 1.day.from_now)
      end
    end

    def open_page(session = record)
      delete_account!(gone)
      log_in!(trainer)
      get staff_training_session_path(session)
    end

    def rows = page.css("#training-session-users-table tr").reject { |row| row.css("td").empty? }

    def row(name) = rows.find { |candidate| candidate.at_css("td.user-name").text.squish == name }

    def cells(name) = row(name).css("td").map { |cell| cell.text.squish }

    it "lists a deleted trainee with this session's exams, but no profile link, email, certifications or button" do
      open_page

      expect(rows.size).to eq(2)
      expect(cells("Gus Gone (deleted account)")[2]).to eq("")
      expect(cells("Gus Gone (deleted account)")[3]).to eq("")
      expect(cells("Gus Gone (deleted account)")[4]).to eq("E1: Failed")
      expect(cells("Gus Gone (deleted account)")[5]).to eq(training.name)
      expect(row("Gus Gone (deleted account)").css("a, button, form, input")).to be_empty
      expect(trainee_links).to be_empty
      expect(response.body).not_to include("gus.gone@uottawa.ca")
    end

    it "keeps the email and the buttons of a live trainee" do
      open_page

      expect(cells("Lena Live")[2]).to eq("lena.live@uottawa.ca")
      expect(row("Lena Live").at_css("td.user-name a")["href"]).to eq(user_path("lenalive"))
      expect(row("Lena Live").css("a.x-button").size).to eq(1)
      expect(row("Lena Live").css("form").size).to eq(1)
    end

    it "does not offer a deleted trainee to be added again" do
      create(:lab_session, user: gone, space: space, sign_in_time: 1.hour.ago, sign_out_time: 1.hour.from_now)
      open_page

      expect(page.css("#space-users-table td.user-name")).to be_empty
    end

    # A trainee who is inside is in the session's table already: their certificates are read once.
    it "reads the certificates of a trainee who is inside only once" do
      certificate_reads = lambda do
        capture_queries { get staff_training_session_path(record) }.grep(/\ASELECT .* FROM "certifications"/).size
      end
      log_in!(trainer)
      outside = certificate_reads.call
      create(:lab_session, user: live, space: space, sign_in_time: 1.hour.ago, sign_out_time: 1.hour.from_now)

      expect(certificate_reads.call).to eq(outside)
    end

    it "does not read the certification list of a deleted trainee" do
      delete_account!(gone)
      only_gone
      log_in!(trainer)

      queries = capture_queries { get staff_training_session_path(only_gone) }
      rows_read = queries.grep(/\ASELECT "certifications"\.\* FROM/)

      expect(rows_read).to be_empty
    end

    it "offers to certify nobody when every trainee's account is deleted" do
      open_page(only_gone)

      expect(rows.map { |found| found.at_css("td.user-name").text.squish }).to eq(["Gus Gone (deleted account)"])
      expect(page.css("form[action^='#{certify_trainees_staff_training_session_path(only_gone)}']")).to be_empty
    end
  end

  describe "what the session page writes" do
    before do
      record
      delete_account!(gone)
      log_in!(trainer)
    end

    def enrolled = record.display_users.reload.map(&:username)

    it "certifies the live trainees only" do
      post certify_trainees_staff_training_session_path(record)

      expect(Certification.where(training_session: record).pluck(:user_id)).to eq([live.id])
    end

    it "keeps a deleted trainee in the session when a live one is removed" do
      patch staff_training_session_path(record), params: { dropped_users: ["lenalive"], changed_params: { course: "" } }

      expect(enrolled).to eq(["gusgone"])
    end
  end

  describe "a deleted account's username or id sent by hand",
           mutant_expression: ["Staff::TrainingSessionsController#update", "ExamsController#create_for_single_user"] do
    before do
      record
      delete_account!(gone)
      log_in!(trainer)
    end

    def change_roster(session, **lists)
      patch staff_training_session_path(session), params: { changed_params: { course: "" }, **lists }
    end

    def enrolled(session) = session.display_users.reload.map(&:username)

    it "changes nothing on the roster when dropped or added" do
      change_roster(record, dropped_users: ["gusgone"])
      expect(enrolled(record)).to contain_exactly("lenalive", "gusgone")

      empty = session_of
      change_roster(empty, added_users: ["gusgone"])
      expect(enrolled(empty)).to be_empty
    end

    it "answers 404 to resending an exam" do
      create(:question, trainings: [training], level: "Beginner")

      expect { post create_for_single_user_exams_path, params: { training_session_id: record.id, user_id: gone.id } }
        .not_to change(Exam, :count)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "the admin session list" do
    before do
      record
      delete_account!(gone)
      log_in!(create(:user, :admin))
      get admin_training_sessions_path
    end

    it "counts and names a deleted trainee, without a profile link" do
      cell = page.css("td[data-sort-as]").last

      expect(cell["data-sort-as"]).to eq("2")
      expect(cell.css(".clickable-username").map { |name| name.text.squish })
        .to contain_exactly("Lena Live", "Gus Gone (deleted account)")
      expect(trainee_links).to be_empty
    end
  end
end
