require "rails_helper"

RSpec.describe StaffNeededCalendar, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:space).without_validating_presence }
    end
  end

  describe "characterization (chunk 14)" do
    let(:space) { create(:space) }

    it "requires a calendar_url at the database level" do
      expect { described_class.create!(space: space) }.to raise_error(ActiveRecord::NotNullViolation)
    end

    it "allows only one open_hours calendar per space (validation, backed by a partial unique index)" do
      described_class.create!(space: space, calendar_url: "https://x.test/a.ics", role: "open_hours")
      second = described_class.new(space: space, calendar_url: "https://x.test/b.ics", role: "open_hours")
      expect(second).not_to be_valid
      expect(second.errors[:space_id]).to eq(["can only have one open_hours calendar"])
      expect(described_class.create!(space: create(:space), calendar_url: "https://x.test/c.ics", role: "open_hours")).to be_persisted
      expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "accepts only the roles nil, blank and open_hours (makeroom was removed in chunk 20a)" do
      expect(described_class.new(space: space, calendar_url: "https://x.test/u.ics", role: "x")).not_to be_valid
      expect(described_class.new(space: space, calendar_url: "https://x.test/u.ics", role: "makeroom")).not_to be_valid
      [nil, "", "open_hours"].each do |role|
        expect(described_class.new(space: space, calendar_url: "https://x.test/u.ics", role: role)).to be_valid
      end
    end
  end

  describe "calendar link", mutant_expression: ["StaffNeededCalendar*", "CalendarLinkValidator*"] do
    def calendar(link, **attributes) = described_class.new(calendar_url: link, **attributes)

    it "accepts an http, https or webcal link, and no link" do
      ["http://x.test/a.ics", "https://x.test/a.ics", "webcal://x.test/a.ics", ""].each do |link|
        expect(calendar(link)).to be_valid, link
      end
    end

    it "refuses a link that cannot be fetched" do
      ["htps://x.test/a.ics", "x.test/a.ics", "https:/x.test/a.ics", "https://x.test:8080/a.ics"].each do |link|
        record = calendar(link)
        expect(record).not_to be_valid, link
        expect(record.errors[:calendar_url]).to eq(["must be an http or https link"])
      end
    end

    it "does not check a link the space already held" do
      expect(calendar("x.test/a.ics", link_already_stored: true)).to be_valid
    end

    it "keeps an older row with such a link editable until the link changes" do
      old = described_class.create!(calendar_url: "https://x.test/a.ics")
      old.update_columns(calendar_url: "x.test/a.ics")

      expect(old.reload.update(name: "Renamed")).to be(true)
      expect(old.update(calendar_url: "x.test/b.ics")).to be(false)
    end
  end

  describe ".replace_for_space!" do
    let(:space) { create(:space) }

    def stored(of = space) = described_class.where(space: of).order(:id).pluck(:calendar_url)

    # A row as it was saved before links were checked.
    def held(link, of: space)
      described_class.create!(space: of, calendar_url: "").update_columns(calendar_url: link)
    end

    def replace(*links) = described_class.replace_for_space!(space.id, links.map { |link| { calendar_url: link } })

    it "puts the rows given in place of the space's, and leaves those of other spaces" do
      other = create(:space)
      held("https://x.test/old.ics")
      held("https://x.test/other.ics", of: other)

      replace("https://x.test/new.ics")

      expect(stored).to eq(["https://x.test/new.ics"])
      expect(stored(other)).to eq(["https://x.test/other.ics"])
    end

    it "keeps a link the space already held, with blanks around either or sent twice" do
      held("  x.test/a.ics")
      held("x.test/b.ics ")

      replace("x.test/a.ics ", " x.test/b.ics", "x.test/a.ics")

      expect(stored).to eq(["x.test/a.ics ", " x.test/b.ics", "x.test/a.ics"])
    end

    it "refuses a value that is not text as it refuses any other link" do
      expect { replace(7) }.to raise_error(ActiveRecord::RecordInvalid)
    end

    it "keeps the old rows when a new link is refused, another space's link included" do
      held("https://x.test/old.ics")
      held("x.test/other.ics", of: create(:space))

      expect { replace("https://x.test/new.ics", "x.test/other.ics") }.to raise_error(ActiveRecord::RecordInvalid)
      expect(stored).to eq(["https://x.test/old.ics"])
    end
  end

  describe "color" do
    let(:space) { create(:space) }

    def calendar(color) = described_class.new(space: space, calendar_url: "https://x.test/u.ics", color: color)

    it "accepts a #rrggbb value, a blank value and no value" do
      ["#3788d8", "", nil].each { |color| expect(calendar(color)).to be_valid }
    end

    it "normalizes case and surrounding whitespace" do
      expect(calendar(" #E6194B ").tap(&:validate).color).to eq("#e6194b")
    end

    it "rejects anything else" do
      ["red", "#fff", "#ggg000", "#e6194b;background:url(x)", "url(x)", "#e6194b\nx"].each do |color|
        expect(calendar(color)).not_to be_valid, "expected #{color.inspect} to be rejected"
      end
    end

    it "keeps an older row with a stored value editable until its colour changes" do
      old = described_class.create!(space: space, calendar_url: "https://x.test/u.ics")
      old.update_columns(color: "teal")
      expect(old.reload.update(name: "Renamed")).to be(true)
      expect(old.update(color: "navy")).to be(false)
      expect(old.update(color: "#008080")).to be(true)
    end
  end
end

RSpec.describe StaffNeededCalendar, "on the admin calendar", type: :model do
  it "is named, or called Unnamed Calendar" do
    expect(described_class.new(name: "Hours").display_name).to eq("Hours")
    expect(described_class.new(name: "").display_name).to eq("Unnamed Calendar")
  end

  it "carries the id its imported rows have" do
    url = "https://calendar.example/open.ics"
    expect(described_class.new(calendar_url: url).feed_id).to eq(ImportedCalendar.new(url, "Hours", nil).id)
  end

  it "lists only the calendars with a link" do
    linked = described_class.create!(calendar_url: "https://calendar.example/a.ics")
    described_class.create!(calendar_url: "")

    expect(described_class.linked).to eq([linked])
  end

  it "sends its source also when the calendar could not be read, without rows, and says so" do
    url = "https://calendar.example/room.ics"
    calendar = described_class.new(calendar_url: url, name: "Room")
    window = CalendarWindow.week_of(RecurrenceRule::ZONE.local(2099, 1, 5))
    allow(IcsFetcher).to receive(:get).with(url, any_args).and_return(nil)

    unreadable = { id: calendar.feed_id, color: calendar.display_color, events: [], unreadable: true }
    expect(calendar.admin_feed_source(window)).to eq(unreadable)

    event = ["BEGIN:VEVENT", "UID:a@ics.test", "DTSTART:20990105T150000Z", "DTEND:20990105T160000Z", "END:VEVENT"]
    body = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN", *event, "END:VCALENDAR"].join("\r\n")
    allow(IcsFetcher).to receive(:get).with(url, any_args).and_return(body)
    source = calendar.admin_feed_source(window)

    drawn = { id: calendar.feed_id, color: calendar.display_color }
    expect(source.slice(:id, :color, :unreadable)).to eq(**drawn, unreadable: false)
    expect(source[:events].sole[:extendedProps]).to include(name: "Room")
  end
end

RSpec.describe StaffNeededCalendar, "on the opening-hours calendar", type: :model do
  let(:url) { "https://calendar.example/hours.ics" }
  let(:week) { CalendarWindow.new(RecurrenceRule::ZONE.local(2099, 1, 4), RecurrenceRule::ZONE.local(2099, 1, 11)) }
  let(:ics) do
    ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN", "BEGIN:VEVENT", "UID:open@ics.test", "DTSTAMP:20270101T000000Z",
     "DTSTART:20990105T150000Z", "DTEND:20990105T160000Z", "SUMMARY:Open", "END:VEVENT", "END:VCALENDAR"].join("\r\n")
  end

  it "is named after its space, else after itself" do
    expect(described_class.new(space: build(:space, name: "Makerspace"), name: "Hours").hours_name).to eq("Makerspace")
    expect(described_class.new(name: "Hours").hours_name).to eq("Hours")
  end

  it "is drawn in its own colour, else in one made from its link" do
    expect(described_class.new(calendar_url: url, color: "#123456").display_color).to eq("#123456")
    expect(described_class.new(calendar_url: url).display_color).to eq(ApplicationController.helpers.generate_color_from_id(url))
  end

  it "lists the linked opening-hours calendars in the order they were added" do
    described_class.create!(calendar_url: url, role: "open_hours", space: create(:space, name: "First"))
    described_class.create!(calendar_url: "https://calendar.example/b.ics", role: "open_hours", space: create(:space, name: "Second"))
    described_class.create!(calendar_url: "", role: "open_hours", space: create(:space))
    described_class.create!(calendar_url: url)

    expect(described_class.open_hours.map(&:hours_name)).to eq(%w[First Second])
  end

  it "sends its feed's occurrences in the window as one source under the feed's id and its colour" do
    allow(IcsFetcher).to receive(:get).with(url, any_args).and_return(ics)
    source = described_class.new(calendar_url: url, color: "#123456", name: "Hours").hours_feed_source(week)

    expect(source.slice(:id, :color)).to eq(id: Digest::MD5.hexdigest(url), color: "#123456")
    expect(source[:events].map { |row| row.values_at(:title, :start) }).to eq([["Open", "2099-01-05T10:00:00-05:00"]])
    expect(source[:events].sole[:extendedProps]).to include(name: "Hours")
  end

  it "gives each link of the calendars asked about once, leaving out those with none" do
    here = create(:space)
    [url, url, "", "https://calendar.example/two.ics"].each { |link| described_class.create!(space: here, calendar_url: link) }
    described_class.create!(space: create(:space), calendar_url: "https://calendar.example/elsewhere.ics")

    expect(described_class.where(space: here).links).to contain_exactly(url, "https://calendar.example/two.ics")
    expect(described_class.links.size).to eq(3)
  end

  it "names the rows after its space" do
    allow(IcsFetcher).to receive(:get).with(url, any_args).and_return(ics)
    calendar = described_class.new(calendar_url: url, space: build(:space, name: "Makerspace"))
    rows = calendar.hours_feed_source(week)[:events]
    expect(rows.sole[:extendedProps]).to include(name: "Makerspace")
  end

  it "sends no source when the server gives no body" do
    allow(IcsFetcher).to receive(:get).with(url, any_args).and_return(nil)
    expect(described_class.new(calendar_url: url).hours_feed_source(week)).to be_nil
  end
end
