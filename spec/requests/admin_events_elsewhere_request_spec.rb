# frozen_string_literal: true

require "rails_helper"

# The events of other spaces that keep a space's staff, which the admin calendar's staff view shows beside its own.
# The week of Sunday, March 14, 2027, when the clocks go forward.
RSpec.describe "The events in other spaces of a space's staff",
  type: :request,
  mutant_expression: %w[Admin::CalendarController#events_elsewhere_json Event.rows_elsewhere Event#rows_elsewhere] do
  let(:space) { create(:space, name: "Calendar Lab") }
  let(:other) { create(:space, name: "Brunsfield") }
  let(:admin) { create(:user, :admin) }
  let(:sam) { listed(create(:user, :staff, name: "Sam")) }

  def listed(user, in_space = space)
    create(:staff_space, user: user, space: in_space)
    user
  end

  def at(day, hour) = Time.find_zone!("America/Toronto").local(2027, 3, day, hour)

  def event(people, from: at(16, 10), hours: 4, in_space: other, **attributes)
    create(:event, space: in_space, start_time: from, end_time: from + hours.hours, **attributes).tap do |event|
      people.each { |user| create(:event_assignment, event: event, user: user) }
    end
  end

  def ask(params = { start: "2027-03-14", end: "2027-03-21" }, id: space.id)
    get events_elsewhere_json_admin_calendar_index_path(id: id), params: params,
                                                                   headers: { "Accept" => "application/json" }
  end

  def rows = response.parsed_body

  def sign_in(user) = post(login_authentication_path, params: { username_email: user.username, password: "asa32A353#" })

  describe "for an admin" do
    before { sign_in(admin) }

    it "gives who is kept, from when to when, in which space, and whether it is a draft" do
      shift = event([sam])

      ask

      expect(rows).to eq([{
        "id" => "elsewhere-#{shift.id}-#{sam.id}", "allDay" => false,
        "start" => "2027-03-16T10:00:00-04:00", "end" => "2027-03-16T14:00:00-04:00",
        "extendedProps" => { "elsewhere" => { "userId" => sam.id, "space" => "Brunsfield", "draft" => false } }
      }])
    end

    it "marks a draft, gives each person on a shift a row, and each person once" do
      kim = listed(create(:user, :admin, name: "Kim"))
      event([sam, kim, sam], draft: true)

      ask

      expect(rows.map { |row| row["extendedProps"]["elsewhere"].values_at("userId", "draft") })
        .to contain_exactly([sam.id, true], [kim.id, true])
      expect(rows.map { |row| row["id"] }.uniq.size).to eq(2)
    end

    it "leaves out this space's own events, people not on its staff list, and those of its list who are no staff" do
      outsider = listed(create(:user, :staff), other)
      member = listed(create(:user, :regular_user))
      event([sam], in_space: space)
      event([outsider, member])
      event([])
      shared = event([outsider, sam, member])

      ask

      expect(rows.map { |row| row["id"] }).to eq(["elsewhere-#{shared.id}-#{sam.id}"])
    end

    it "keeps to the week asked for" do
      event([sam], from: at(9, 10))
      event([sam], from: at(23, 10))
      event([sam], from: at(13, 22), hours: 4)

      ask

      expect(rows.map { |row| row["start"] }).to eq(["2027-03-13T22:00:00-05:00"])
    end

    it "gives a series its occurrences of the week, on the clock, without the days taken out" do
      rule = "DTSTART:20270301T140000Z\nRRULE:FREQ=DAILY;UNTIL=20270317T235959Z\nEXDATE:20270315T130000Z"
      series = event([sam], from: at(1, 9), hours: 2, recurrence_rule: rule)

      ask

      expect(rows.map { |row| row["start"] })
        .to eq(%w[2027-03-14T09:00:00-04:00 2027-03-16T09:00:00-04:00 2027-03-17T09:00:00-04:00])
      expect(rows.map { |row| row["id"] }.uniq.size).to eq(3)
      # nothing of the series but who, where and whether a draft
      expect(rows.first).to eq({
        "id" => "elsewhere-#{series.id}@#{at(14, 9).to_i}-#{sam.id}", "allDay" => false,
        "start" => "2027-03-14T09:00:00-04:00", "end" => "2027-03-14T11:00:00-04:00",
        "extendedProps" => { "elsewhere" => { "userId" => sam.id, "space" => "Brunsfield", "draft" => false } }
      })
    end

    it "keeps a series on the clock over the night the clocks go back" do
      event([sam], from: Time.find_zone!("America/Toronto").local(2027, 11, 5, 23), hours: 4,
                   recurrence_rule: "DTSTART:20271106T030000Z\nRRULE:FREQ=DAILY;UNTIL=20271108T235959Z")

      ask({ start: "2027-11-06", end: "2027-11-08" })

      expect(rows.map { |row| row.values_at("start", "end") })
        .to eq([%w[2027-11-05T23:00:00-04:00 2027-11-06T03:00:00-04:00],
                %w[2027-11-06T23:00:00-04:00 2027-11-07T03:00:00-05:00],
                %w[2027-11-07T23:00:00-05:00 2027-11-08T03:00:00-05:00]])
    end

    it "leaves out a deleted account" do
      gone = listed(create(:user, :staff))
      event([sam, gone])
      gone.update_column(:deleted, true)

      ask

      expect(rows.map { |row| row["extendedProps"]["elsewhere"]["userId"] }).to eq([sam.id])
    end

    it "gives a series that cannot be read once, at its own start, marked in whatever week, and reports it" do
      series = event([sam], from: at(15, 9))
      series.update_column(:recurrence_rule, "RRULE:FREQ=SECONDLY")
      expect(Rails.error).to receive(:report)
        .with(kind_of(RecurringSeries::UnsupportedRule), context: { event_id: series.id })

      ask

      expect(rows).to eq([{
        "id" => "elsewhere-#{series.id}-#{sam.id}", "allDay" => false,
        "start" => "2027-03-15T09:00:00-04:00", "end" => "2027-03-15T13:00:00-04:00",
        "extendedProps" => { "elsewhere" => { "userId" => sam.id, "space" => "Brunsfield", "draft" => false },
                             "unreadableSeries" => true }
      }])

      allow(Rails.error).to receive(:report)
      ask({ start: "2027-06-06", end: "2027-06-13" })

      expect(rows.map { |row| row["extendedProps"]["unreadableSeries"] }).to eq([true])
    end

    it "marks a whole day, its times as the space's own feed writes them" do
      event([sam], from: at(16, 0), hours: 24)

      ask

      expect(rows.map { |row| row.values_at("allDay", "start", "end") })
        .to eq([[true, "2027-03-16T00:00:00-04:00", "2027-03-17T00:00:00-04:00"]])
    end

    it "asks the database as much for many shifts as for one" do
      event([sam])
      ask
      one = count_queries { ask }
      3.times { |i| event([sam, listed(create(:user, :staff))], in_space: create(:space, name: "Room #{i}")) }

      expect(count_queries { ask }).to eq(one)
      expect(rows.size).to eq(7)
    end

    it "refuses a window it cannot read, or one too long" do
      ask({ start: "soon", end: "2027-03-21" })
      expect(response).to have_http_status(:bad_request)
      expect(rows).to eq("error" => I18n.t("errors.calendar.window_invalid"))

      ask({ start: "2027-01-01", end: "2027-12-31" })
      expect(response).to have_http_status(:bad_request)

      ask({})
      expect(response).to have_http_status(:bad_request)
    end

    it "answers nothing for a space there is none of" do
      event([sam])

      ask(id: 0)

      expect(rows).to eq([])
    end
  end

  describe "for anybody else" do
    before { event([sam]) }

    it "asks a guest to sign in" do
      ask

      expect(response).to have_http_status(:unauthorized)
      expect(response.body).not_to include("Brunsfield")
    end

    [%i[regular_user], %i[staff], %i[volunteer_with_volunteer_program]].each do |role|
      it "refuses a #{role.first}" do
        user = create(:user, *role)
        sign_in(user)

        ask

        expect(response).to have_http_status(:forbidden)
        expect(response.body).not_to include("Brunsfield")
      end
    end
  end
end
