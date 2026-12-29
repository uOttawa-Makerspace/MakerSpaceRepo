# frozen_string_literal: true

require "rails_helper"

# The report pages name and count a person whose account was deleted afterwards. What they read for those people
# must not cost queries that grow with the rows.
RSpec.describe "Admin report pages and deleted accounts",
  type: :request,
  mutant_expression: "Admin::ReportGeneratorController*" do
  include Chunk18Helpers

  let(:march10) { Time.utc(2026, 3, 10, 15, 0, 0) }
  let(:range) { { start_date: "2026-03-01", end_date: "2026-03-31" } }
  let!(:space) { create(:space, name: "Alpha") }

  before { c18_sign_in(:admin) }

  def person(name, **attrs) = create(:user, :student, name: name, created_at: march10, **attrs)

  def show(type, params = range)
    get admin_report_generator_index_path, params: params.merge(report_type: type)
    expect(response).to have_http_status(:ok)
  end

  def queries_of(type)
    show(type) # the first request also warms caches
    count_queries { show(type) }
  end

  describe "training attendees", mutant_expression: "Admin::ReportGeneratorController#index" do
    let(:instructor) { create(:user, :admin, name: "Ina Instructor") }
    let(:welding_session) { create(:training_session, user: instructor, space: space, created_at: march10) }

    def attendee(name, **attrs)
      user = person(name, **attrs)
      create(:certification, user: user, training_session: welding_session, created_at: march10)
      user
    end

    def cells = response.parsed_body.css("#accordion-Alpha tr td").map { |cell| cell.text.strip }

    def profile_link(user) = response.parsed_body.css("#accordion-Alpha a[href='#{user_path(user.username)}']")

    it "names a deleted attendee and instructor, marked and without a link to the profile" do
      left = attendee("Lee Left", email: "lee.left@uottawa.ca")
      left.soft_delete!
      instructor.soft_delete!

      show("training_attendees")

      expect(cells.values_at(0, 1, 4)).to eq(["Lee Left (deleted account)", "lee.left@uottawa.ca",
                                              "Ina Instructor (deleted account)"])
      expect(profile_link(left)).to be_empty
      expect(profile_link(instructor)).to be_empty
    end

    it "links a live attendee and instructor to their profiles" do
      stays = attendee("Stan Stays")

      show("training_attendees")

      expect(profile_link(stays).text).to eq("Stan Stays")
      expect(profile_link(instructor).text).to eq("Ina Instructor")
    end
  end

  describe "trainings", mutant_expression: %w[Admin::ReportGeneratorController#index
                                              Admin::ReportGeneratorController#trainings] do
    let(:welding) { create(:training, name_en: "Welding") }

    def session_with_deleted_trainee
      session = create(:training_session, space: space, training: welding, created_at: march10)
      session.users = [person("Stan"), person("Lee")]
      session.users.last.soft_delete!
    end

    it "counts an attendee whose account is deleted" do
      session_with_deleted_trainee

      show("trainings")

      expect(response.body).to include('[["Welding",2]]')
    end

    it "runs the same number of queries for more sessions" do
      2.times { session_with_deleted_trainee }
      few = queries_of("trainings")
      2.times { session_with_deleted_trainee }

      expect(queries_of("trainings")).to eq(few)
    end
  end

  describe "frequent visitors", mutant_expression: %w[Admin::ReportGeneratorController#index
                                                      Admin::ReportGeneratorController#frequent_visitors
                                                      Admin::ReportGeneratorController#on_weekends
                                                      Admin::ReportGeneratorController#top_visitors] do
    def visitor(name, visits:, deleted: false)
      user = person(name, username: name.parameterize)
      visits.times { create(:lab_session, space: space, user: user, created_at: march10 + 4.days) }
      user.soft_delete! if deleted
      user
    end

    def listed
      response.parsed_body.css(".tab-pane ol").map do |list|
        list.css("li").map { |item| item.text.squish }
      end
    end

    it "lists each visitor whose account is deleted with their visits, marked and without a link" do
      visitor("lee", visits: 3, deleted: true)
      visitor("stan", visits: 2)
      gone = visitor("gil", visits: 1, deleted: true)

      show("frequent_visitors")

      lines = ["lee (deleted account): 3 Visits", "stan: 2 Visits", "gil (deleted account): 1 Visits"]
      # 14 March 2026 is a Saturday: the weekend list holds the same visits
      expect(listed).to eq([lines, lines])
      expect(response.parsed_body.css("a[href='#{user_path(gone.username)}']")).to be_empty
      expect(response.parsed_body.css("a[href='#{user_path('stan')}']").size).to eq(2)
    end

    it "runs the same number of queries for more visitors" do
      visitor("one", visits: 1, deleted: true)
      few = queries_of("frequent_visitors")
      visitor("two", visits: 1, deleted: true)
      visitor("three", visits: 1)

      expect(queries_of("frequent_visitors")).to eq(few)
    end
  end

  describe "the counts of the other pages", mutant_expression: "Admin::ReportGeneratorController#index" do
    before do
      left = person("Lee Left")
      session = create(:training_session, space: space, created_at: march10)
      create(:certification, user: left, training_session: session, created_at: march10)
      create(:lab_session, space: space, user: left, created_at: march10)
      left.soft_delete!
    end

    it "new users counts the deleted account" do
      show("new_users", { start_date: "2026-03-10", end_date: "2026-03-10" })

      expect(response.body).to include("Displaying 1 user<")
    end

    it "certifications and visitors count what the deleted account did" do
      show("certifications")
      expect(response.body).to include("Displaying 1 certification<")

      show("visitors")
      expect(response.body).to include("Displaying 1 lab session<")
    end
  end
end
