# frozen_string_literal: true

require "rails_helper"

# What the rows of the staff dashboard's search page show: the results of the search, and under them
# the dashboard's own tables of the people inside the space and of those who left it.
RSpec.describe "Staff dashboard search rows", type: :request do
  include StaffDashboardSpecHelpers

  # Two months before this is still in the same year, and no clock change is near.
  let(:now) { Time.zone.local(2026, 6, 17, 14, 0) }
  let!(:space) { create(:space, name: "Here Lab") }
  let!(:elsewhere) { create(:space, name: "Elsewhere Lab") }
  let!(:staff) { sign_in_as(:staff, space: space) }
  let!(:visitor) do
    create(:user, :regular_user, name: "Vera Visitor", username: "vera1", email: "vera@example.test",
                                 flagged: true, flag_message: "; late twice")
  end

  around { |example| travel_to(now) { example.run } }

  def visit_of(user, place, signed_in:, signed_out:)
    create(:lab_session, user: user, space: place,
                         sign_in_time: signed_in, sign_out_time: signed_out, created_at: signed_in)
  end

  def training(name_en, place)
    create(:training, name_en: name_en, name_fr: "#{name_en} FR").tap { |training| training.spaces << place }
  end

  def trainer(name) = create(:user, :admin, name: name)

  def certify(user, training, place, by:)
    session = create(:training_session, training: training, space: place, user: by)
    create(:certification, user: user, training_session: session, training: training)
  end

  # Earned through a proficient project: there is no training session.
  def certify_by_project(user, training, by:)
    certification = create(:certification, user: user, training_session: nil, training: nil)
    project = create(:proficient_project, training: training)
    create(:proficient_project_session, user: by, certification: certification, proficient_project: project)
  end

  # The row of a person, in the table whose body or id is given.
  def row_of(table, user)
    Nokogiri::HTML(response.body).css("#{table} tr").find { |row| row.at_css("a")&.text&.strip == user.name }
  end

  def texts(row) = row.css("> td").map { |cell| cell.text.squish }

  def button_of(row) = [row.at_css("td:last-child form")["action"], row.at_css("td:last-child button")["aria-label"]]

  def sign_out_button(user) = [staff_dashboard_sign_out_users_path(dropped_users: [user.username]), "Sign out"]

  describe "the table of the people inside" do
    before do
      certify(visitor, training("Laser Here", space), space, by: trainer("Tess Trainer"))
      certify(visitor, training("Welding There", elsewhere), elsewhere, by: trainer("Theo Trainer"))
      certify_by_project(visitor, training("Project Skill", space), by: trainer("Pat Approver"))
      create(:membership, user: visitor)
      visit_of(visitor, space, signed_in: 3.months.ago, signed_out: 3.months.ago + 1.hour)
      visit_of(visitor, space, signed_in: 40.days.ago, signed_out: 40.days.ago + 1.hour)
      visit_of(visitor, elsewhere, signed_in: 3.days.ago, signed_out: 3.days.ago + 1.hour)
      visit_of(visitor, space, signed_in: 1.hour.ago, signed_out: 2.hours.from_now)
    end

    def show(locale: "en")
      get staff_dashboard_search_path, params: { username: visitor.username, locale: locale }
      expect(response).to have_http_status(:ok)
      row_of("#signed-in-table", visitor)
    end

    def certificates(row) = row.css(".cert-holder").map { |holder| holder.children.first.text.strip }

    it "lists the certificates for the space's trainings only" do
      expect(certificates(show)).to contain_exactly("Laser Here", "Project Skill")
    end

    it "names the trainings in the language of the page" do
      expect(certificates(show(locale: "fr"))).to contain_exactly("Laser Here FR", "Project Skill FR")
    end

    it "shows the membership, the card menu, the flag, the visits, the last visit and a way to sign out" do
      row = show
      cells = texts(row)

      expect(cells.size).to eq(7)
      expect(cells[0]).to include(visitor.name, "External Member", "RFID card not set")
      expect(cells.values_at(1, 4, 5)).to eq([visitor.email, "2", "3 days ago at Elsewhere Lab"])
      expect(cells[2]).to include("See Flag", "(1) late twice")
      expect(button_of(row)).to eq(sign_out_button(visitor))
    end

    it "counts the people inside and gives no two card menus one id" do
      show
      page = Nokogiri::HTML(response.body)
      menus = page.css("[id*='unlinked_card_menu_']").map { |button| button["id"] }

      expect(page.at_css("#SpaceUserCount").text.squish).to eq("1 user inside Here Lab")
      expect(menus).to contain_exactly("unlinked_card_menu_#{visitor.id}", "search_unlinked_card_menu_#{visitor.id}")
    end
  end

  describe "the table of those who left" do
    let!(:gone) { create(:user, :regular_user, name: "Gus Gone", username: "gus1", email: "gus@example.test") }

    before do
      create(:membership, user: gone)
      visit_of(gone, elsewhere, signed_in: 3.days.ago, signed_out: 3.days.ago + 1.hour)
      visit_of(gone, space, signed_in: 5.hours.ago, signed_out: 4.hours.ago)
      get staff_dashboard_search_path, params: { query: "nobody-by-this-name" }
    end

    it "shows the membership, the email, when they left this space and a way to sign in" do
      row = row_of("#signed-out-users", gone)

      expect(texts(row)[0]).to include(gone.name, "External Member")
      expect(texts(row)[1..2]).to eq([gone.email, "about 4 hours ago at Here Lab"])
      expect(button_of(row)).to eq([staff_dashboard_sign_in_users_path(added_users: [gone.username]), "Sign in"])
    end
  end

  describe "the results of the search" do
    let!(:gone) do
      create(:user, :regular_user, name: "Vera Gone", username: "vera2", email: "gone@example.test")
    end
    let!(:never) do
      create(:user, :regular_user, name: "Vera Never", username: "vera3", email: "never@example.test")
    end

    before do
      [visitor, gone, never].each do |user|
        certify(user, training("Skill of #{user.name}", space), space, by: trainer("Tess Trainer"))
      end
      visit_of(visitor, space, signed_in: 1.hour.ago, signed_out: 2.hours.from_now)
      visit_of(gone, elsewhere, signed_in: 5.hours.ago, signed_out: 4.hours.ago)
      get staff_dashboard_search_path, params: { query: "Vera" }
    end

    def result(user) = row_of("#table-js-search", user)

    it "shows each person's email, last visit and whether they are signed in" do
      expect(texts(result(visitor))[1..3]).to eq([visitor.email, "about 2 hours ago at Here Lab", "Signed In"])
      expect(texts(result(gone))[1..3]).to eq([gone.email, "about 4 hours ago at Elsewhere Lab", "Signed Out"])
      expect(texts(result(never))[1..3]).to eq([never.email, "", "Signed Out"])
    end

    it "offers to sign out who is in and to sign in who is not" do
      expect(button_of(result(visitor))).to eq(sign_out_button(visitor))
      [gone, never].each do |user|
        sign_in = [staff_dashboard_sign_in_users_path(added_users: [user.username]), "Sign in"]
        expect(button_of(result(user))).to eq(sign_in)
      end
    end
  end

  it "answers the staff app with the four fields and nothing of the certificates or visits" do
    certify(visitor, training("Laser Here", space), space, by: trainer("Tess Trainer"))
    visit_of(visitor, space, signed_in: 1.hour.ago, signed_out: 2.hours.from_now)

    get staff_dashboard_search_path(format: :json), params: { username: visitor.username }

    fields = { id: visitor.id, name: "Vera Visitor", username: "vera1", email: "vera@example.test" }
    expect(response.body).to eq([fields].to_json)
  end
end
