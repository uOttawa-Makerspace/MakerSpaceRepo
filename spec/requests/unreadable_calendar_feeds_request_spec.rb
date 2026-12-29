# frozen_string_literal: true

require "rails_helper"

# A linked calendar that cannot be read: the admin calendar's feeds say so, so the page can name it. The public
# opening hours feed, which reads calendars the same way, says nothing new.
RSpec.describe "Linked calendars that cannot be read", type: :request do
  include ActiveSupport::Testing::TimeHelpers
  include SpacesSpecHelpers

  let(:space) { create(:space, name: "Makerspace") }
  let(:week) { { start: "2027-03-14T00:00:00", end: "2027-03-21T00:00:00" } }
  let(:good) { Rails.root.join("spec/fixtures/files/ics/toronto_tzid.ics").binread }
  let(:empty) { ics_document }

  around { |example| travel_to(Time.utc(2027, 2, 1, 12)) { example.run } }

  def link(name) = "https://calendar.example.test/#{name}-secret-path.ics"

  # What each link answers, by its name; :error raises.
  def serve(answers)
    allow(IcsFetcher).to receive(:get) do |url, **|
      answer = answers.transform_keys { |name| link(name) }.fetch(url)
      raise SocketError, "refused" if answer == :error

      answer
    end
  end

  def five_answers = { good: good, gone: nil, refused: :error, page: "<html><body>Sign in</body></html>", bare: empty }

  describe "GET /open_hours" do
    it "answers byte for byte as before, whatever its calendars do" do
      five_answers.each_key do |name|
        named = create(:space, name: name.to_s)
        create(:staff_needed_calendar, role: "open_hours", space: named, calendar_url: link(name), color: "#123456")
      end
      serve(five_answers)

      get open_hours_path, params: week

      id = ->(name) { Digest::MD5.hexdigest(link(name)) }
      row = [%("groupId":"#{id[:good]}","title":"Spring 02:30","display":"auto"),
             %("extendedProps":{"name":"good","description":null,"occurrenceStart":"2027-03-14T07:30:00Z"}),
             %("id":"spring-0230@ics.test@#{Time.utc(2027, 3, 14, 7, 30).to_i}"),
             %("start":"2027-03-14T03:30:00-04:00","end":"2027-03-14T04:30:00-04:00","allDay":false)].join(",")
      sources = [%({"id":"#{id[:good]}","color":"#123456","events":[{#{row}}]})] +
                %i[refused page bare].map { |name| %({"id":"#{id[name]}","color":"#123456","events":[]}) }
      expect(response.body).to eq("[#{sources.join(',')}]")
    end
  end

  describe "the admin calendar", mutant_expression: ["Admin::CalendarController#unavailabilities_json",
                                                    "Admin::CalendarController#imported_calendars_json"] do
    let(:admin) { sign_in_as(:admin) }

    before { StaffSpace.create!(user: admin, space: space) }

    def staff_member(name, *links)
      create(:user, :staff, name: name).tap do |user|
        StaffSpace.create!(user: user, space: space)
        links.each { |link_name| StaffExternalUnavailability.create!(user: user, ics_url: link(link_name)) }
      end
    end

    # One person for each thing a link can answer, and one whose two links differ.
    def staff_of_each_answer
      serve(five_answers.merge(second: good, lost: nil))
      five_answers.each_key { |name| staff_member(name.to_s, name) }
      staff_member("two", :second, :lost)
      staff_member("none")
    end

    def unreadable_by_name
      response.parsed_body.to_h { |member| [member["name"], member["unreadableCalendars"]] }.except(admin.name)
    end

    let(:numbers) { { "good" => 0, "gone" => 1, "refused" => 1, "page" => 1, "bare" => 0, "two" => 1, "none" => 0 } }

    def expect_no_link_in_the_answer
      expect(response.body).not_to include("secret-path")
      expect(response.body).not_to include("calendar.example.test")
    end

    it "counts the linked calendars of each person that cannot be read, and asks each link once" do
      staff_of_each_answer

      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: week

      expect(unreadable_by_name).to eq(numbers)
      expect(response.parsed_body.find { |member| member["name"] == "two" }["unavailabilities"].size).to eq(1)
      expect(IcsFetcher).to have_received(:get).exactly(7).times
      expect_no_link_in_the_answer
    end

    it "gives the ranking of the event dialog the same numbers" do
      staff_of_each_answer

      times = { start: "2027-03-14T03:30:00", end: "2027-03-14T04:00:00" }
      get admin_calendar_staff_conflicts_path, params: { space_id: space.id, **times }

      expect(unreadable_by_name).to eq(numbers)
      busy = response.parsed_body.reject { |member| member["unavailableStarts"].empty? }
      expect(busy.map { |member| member["name"] }).to eq(%w[good two])
      expect(IcsFetcher).to have_received(:get).exactly(7).times
      expect_no_link_in_the_answer
    end

    # The limit of the count: an entry left out of a calendar that was read is only in the error reports.
    it "does not count a calendar that was read and whose only entry has no start" do
      staff_member("partly", :partly)
      entry = "BEGIN:VEVENT\r\nUID:no-start\r\nSUMMARY:Lecture\r\nEND:VEVENT\r\n"
      serve(partly: ics_document.sub("END:VCALENDAR", "#{entry}END:VCALENDAR"))
      allow(Rails.error).to receive(:report).and_call_original

      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: week

      expect(unreadable_by_name).to eq("partly" => 0)
      expect(response.parsed_body.flat_map { |member| member["unavailabilities"] }).to eq([])
      expect(Rails.error).to have_received(:report).once
    end

    it "takes the good copy kept after a failed download as read" do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      staff_member("kept", :good)
      serve(good: good)
      ImportedCalendar.refresh(link(:good))
      serve(good: nil)
      ImportedCalendar.refresh(link(:good))

      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: week

      expect(unreadable_by_name).to eq("kept" => 0)
    end

    it "sends each imported calendar, with whether it could be read, and no rows when it could not" do
      five_answers.each_key do |name|
        create(:staff_needed_calendar, space: space, calendar_url: link(name), color: "#123456")
      end
      serve(five_answers)
      # neither a calendar without a link nor another space's is one of them
      create(:staff_needed_calendar, space: space, calendar_url: "")
      create(:staff_needed_calendar, space: create(:space), calendar_url: link(:good))

      get imported_calendars_json_admin_calendar_index_path(id: space.id), params: week

      id = ->(name) { Digest::MD5.hexdigest(link(name)) }
      sources = response.parsed_body.index_by { |source| source["id"] }
      sent = response.parsed_body.map { |source| source["id"] }
      expect(sent).to match_array(five_answers.keys.map { |name| id[name] })
      %i[gone refused page].each do |name|
        expect(sources[id[name]]).to eq("id" => id[name], "color" => "#123456", "events" => [], "unreadable" => true)
      end
      %i[good bare].each do |name|
        expect(sources[id[name]].keys).to eq(%w[id color events unreadable])
        expect(sources[id[name]]["unreadable"]).to be(false)
      end
      expect(IcsFetcher).to have_received(:get).exactly(5).times
      expect_no_link_in_the_answer
    end

    it "has the warning signs in the page from the start, hidden, in the page's language" do
      user = staff_member("linked", :good)
      create(:staff_needed_calendar, space: space, calendar_url: link(:good))
      serve(good: good)
      admin.update!(space: space)

      words = {
        en: ["A linked calendar of theirs cannot be read.", "This linked calendar cannot be read.",
             "(a linked calendar cannot be read)"],
        fr: ["Un de ses calendriers liés ne peut pas être lu.", "Ce calendrier lié ne peut pas être lu.",
             "(un calendrier lié ne peut pas être lu)"]
      }
      words.each do |locale, (person, calendar, behind_the_name)|
        get admin_calendar_index_path(locale: locale)

        page = Nokogiri::HTML(response.body)
        sign = page.at("[data-admin-calendar-target='unreadableStaff'][data-id='#{user.id}']")
        expect(sign.to_h).to include("role" => "img", "tabindex" => "0", "hidden" => "")
        expect(sign.to_h).to include("aria-label" => person, "title" => person)
        calendar_sign = page.at("[data-admin-calendar-target='unreadableCalendar']")
        expect(calendar_sign.to_h).to include("aria-label" => calendar, "hidden" => "", "data-id" => Digest::MD5.hexdigest(link(:good)))
        expect(page.at("#staff_select")["data-unreadable-calendar"]).to eq(behind_the_name)
      end
      expect(IcsFetcher).not_to have_received(:get)
    end
  end

  describe "a stored unavailability whose repeat rule cannot be read" do
    let(:user) { sign_in_as(:admin) }
    let(:first) { Time.utc(2027, 3, 16, 14) }
    let!(:record) do
      StaffSpace.create!(user: user, space: space)
      rule = "DTSTART:20270316T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=TU"
      times = { start_time: first, end_time: first + 1.hour, recurrence_rule: rule }
      create(:staff_unavailability, user: user, title: "Lecture", **times).tap do |row|
        row.update_column(:recurrence_rule, "#{rule};UNTIL=garbage")
      end
    end

    def expect_one_marked_row(rows)
      row = rows.sole
      own_times = %w[2027-03-16T10:00:00-04:00 2027-03-16T11:00:00-04:00]
      expect(row.values_at("id", "start", "end")).to eq([record.id, *own_times])
      expect(row["extendedProps"]).to include("unreadableSeries" => true, "series" => nil, "recordId" => record.id)
    end

    it "is drawn once at its own start in the admin feed, marked, and reported once" do
      allow(Rails.error).to receive(:report).and_call_original

      get unavailabilities_json_admin_calendar_index_path(id: space.id), params: week

      expect(response).to have_http_status(:ok)
      expect_one_marked_row(response.parsed_body.find { |member| member["id"] == user.id }["unavailabilities"])
      expect(Rails.error).to have_received(:report)
        .with(kind_of(RecurringSeries::UnsupportedRule), context: { unavailability_id: record.id }).once
    end

    it "is drawn the same way on the person's own page" do
      get json_staff_unavailabilities_path, params: week

      expect(response).to have_http_status(:ok)
      expect_one_marked_row(response.parsed_body)
    end

    it "counts for that one time in the ranking" do
      get admin_calendar_staff_conflicts_path,
          params: { space_id: space.id, start: "2027-03-16T10:00:00", end: "2027-03-16T11:00:00",
                    recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=TU" }

      expect(response.parsed_body.sole["unavailableStarts"]).to eq(["2027-03-16T14:00:00Z"])
    end

    it "is not drawn in a week that one time is not in" do
      get json_staff_unavailabilities_path, params: { start: "2027-03-21T00:00:00", end: "2027-03-28T00:00:00" }

      expect(response.parsed_body).to eq([])
    end
  end
end
