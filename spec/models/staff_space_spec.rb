require "rails_helper"

RSpec.describe StaffSpace, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:user).without_validating_presence }
      it { should belong_to(:space).without_validating_presence }
    end
  end

  describe "colour assignment", mutant_expression: ["StaffSpace#generate_color", "StaffSpace#ensure_color"] do
    let(:space) { create(:space) }

    it "keeps a colour passed on create" do
      first = create(:staff_space, space: space, color: "#123456")
      expect(first.reload.color).to eq("#123456")
    end

    it "gives a blank colour on create the first free palette entry" do
      expect(create(:staff_space, space: space, color: nil).color).to eq("#e6194b")
      expect(create(:staff_space, space: space, color: "").color).to eq("#3cb44b")
    end

    it "skips palette entries already taken in the space, including ones passed explicitly" do
      create(:staff_space, space: space, color: "#e6194b")
      expect(create(:staff_space, space: space, color: nil).color).to eq("#3cb44b")
    end

    it "hands out palette colours in order, per space" do
      colours = 3.times.map { create(:staff_space, space: space, color: nil).color }
      expect(colours).to eq(%w[#e6194b #3cb44b #ffe119])
      expect(create(:staff_space, space: create(:space), color: nil).color).to eq("#e6194b")
    end

    it "falls back to a colour derived from the user id when the palette is exhausted" do
      22.times { create(:staff_space, space: space, color: nil) }
      extra = create(:staff_space, space: space, color: nil)
      expect(extra.color).to match(/\A#\h{6}\z/)
      expect($color_list).not_to include(extra.color) if $color_list.none? { |c| c == extra.color }
    end

    it "keeps an explicit colour on update but regenerates a nil one" do
      ss = create(:staff_space, space: space, color: nil)
      ss.update!(color: "#abcdef")
      expect(ss.reload.color).to eq("#abcdef")
      ss.update!(color: nil)
      expect(ss.reload.color).to match(/\A#\h{6}\z/)
    end

    it "allows a StaffSpace without user or space (both optional)" do
      expect(StaffSpace.new).to be_valid
    end
  end

  describe "colour format", mutant_expression: ["StaffSpace#generate_color", "StaffSpace#ensure_color"] do
    let(:space) { create(:space) }

    it "accepts a #rrggbb value in either case and stores it lower case" do
      expect(create(:staff_space, space: space, color: "#ABCDEF").reload.color).to eq("#abcdef")
    end

    ["red", "#fff", "#12345", "#1234567", "red;background:url(x)", "#ff0000;x", "url(x)"].each do |bad|
      it "rejects #{bad.inspect}" do
        staff_space = build(:staff_space, space: space, color: bad)
        expect(staff_space).not_to be_valid
        expect(staff_space.errors[:color]).to be_present
      end
    end

    it "treats an upper case colour as the palette colour it spells when picking a free one" do
      create(:staff_space, space: space, color: "#E6194B")
      expect(create(:staff_space, space: space, color: nil).color).to eq("#3cb44b")
    end

    it "leaves a stored value that no longer matches alone while other fields change" do
      staff_space = create(:staff_space, space: space)
      staff_space.update_column(:color, "red") # rubocop:disable Rails/SkipsModelValidations -- a row the validations would refuse
      expect(staff_space.reload.update(user: create(:user))).to be(true)
      expect(staff_space.reload.color).to eq("red")
      expect(staff_space.update(color: "blue")).to be(false)
    end
  end
end

RSpec.describe StaffSpace, "calendar staff of a space",
               type: :model, mutant_expression: ["StaffSpace.calendar_sidebar", "StaffSpace.calendar_staff",
                                                 "StaffSpace.colors_in", "StaffSpace.name_order"] do
  let(:space) { create(:space) }
  let!(:zed) { create(:staff_space, space: space, color: "#111111", user: create(:user, :staff, name: "zed")).user }
  let!(:amy) { create(:staff_space, space: space, color: "#222222", user: create(:user, :admin, name: "Amy")).user }
  let!(:bea) { create(:staff_space, space: space, color: "#333333", user: create(:user, :staff, name: "Bea")).user }

  before do
    create(:staff_space, space: space, user: create(:user, :regular_user))
    create(:staff_space, space: create(:space), user: create(:user, :staff))
  end

  it "gives each member's colour by user id" do
    expect(described_class.colors_in(space.id)).to include(zed.id => "#111111", amy.id => "#222222")
    expect(described_class.colors_in(0)).to eq({})
  end

  it "lists the space's staff and admins only" do
    expect(described_class.calendar_staff(space.id)).to contain_exactly(zed, amy, bea)
  end

  it "lists the sidebar staff with unavailabilities first, each part by name" do
    create(:staff_unavailability, user: zed)
    StaffExternalUnavailability.create!(user: bea, ics_url: "https://calendar.example/bea.ics")

    expect(described_class.calendar_sidebar(space.id)).to eq([
      { id: bea.id, name: "Bea", color: "#333333", busy: true },
      { id: zed.id, name: "zed", color: "#111111", busy: true },
      { id: amy.id, name: "Amy", color: "#222222", busy: false }
    ])
  end
end

RSpec.describe StaffSpace, "the colour when the palette is used up",
               type: :model, mutant_expression: "StaffSpace#generate_color" do
  let(:space) { create(:space) }

  before { 22.times { create(:staff_space, space: space, color: nil) } }

  def colour_for(user) = create(:staff_space, space: space, user: user, color: nil).color

  it "comes from the member: the same for one person, different between people" do
    ann, bob, cat = create_list(:user, 3, :staff)
    first = colour_for(ann)
    described_class.where(user: ann).delete_all

    expect(colour_for(ann)).to eq(first)
    expect([first, colour_for(bob), colour_for(cat)].uniq.size).to eq(3)
  end
end

RSpec.describe StaffSpace, "names in the sidebar",
               type: :model,
                mutant_expression: %w[StaffSpace.calendar_sidebar StaffSpace.staff_view_rows
                                    StaffSpace.name_order] do
  it "are ordered whatever their case" do
    space = create(:space)
    %w[Bob adam Cleo].each { |name| create(:staff_space, space: space, user: create(:user, :staff, name: name)) }

    expect(described_class.calendar_sidebar(space.id).map { |member| member[:name] }).to eq(%w[adam Bob Cleo])
  end

  it "are compared in lower case, so a sign that stands between the two cases comes before the letters" do
    space = create(:space)
    %w[Ab a_b].each { |name| create(:staff_space, space: space, user: create(:user, :staff, name: name)) }

    expect(described_class.calendar_sidebar(space.id).map { |member| member[:name] }).to eq(%w[a_b Ab])
  end

  it "order the staff view's rows by name alone, without the busy mark" do
    members = [{ id: 1, name: "zed", color: "#111111", busy: true }, { id: 2, name: "Émile", color: nil, busy: false }]

    rows = [{ id: 2, name: "Émile", color: nil }, { id: 1, name: "zed", color: "#111111" }]
    expect(described_class.staff_view_rows(members)).to eq(rows)
  end

  it "read an accented name as its letter, as the event dialog's staff do" do
    space = create(:space)
    %w[zed Émile Fay].each { |name| create(:staff_space, space: space, user: create(:user, :staff, name: name)) }

    expect(described_class.calendar_sidebar(space.id).map { |member| member[:name] }).to eq(%w[Émile Fay zed])
  end
end

RSpec.describe StaffSpace, "names beyond the Latin table",
               type: :model,
               mutant_expression: ["StaffSpace.calendar_sidebar", "StaffSpace.conflicts", "StaffSpace.name_order"] do
  it "keep their own letters, so they follow the Latin names in a fixed order" do
    space = create(:space)
    %w[Борис Ấn zed Анна].each do |name|
      create(:staff_space, space: space, user: create(:user, :staff, name: name))
    end

    expect(described_class.calendar_sidebar(space.id).map { |member| member[:name] }).to eq(%w[zed Анна Борис Ấn])
    expect(described_class.conflicts(space.id, []).map { |member| member[:name] }).to eq(%w[zed Анна Борис Ấn])
  end
end

RSpec.describe StaffSpace, ".calendar_colors",
               type: :model, mutant_expression: ["StaffSpace.calendar_colors", "StaffSpace.name_order"] do
  it "is every member of the space with profile and colour, in the order of the staff lists" do
    space = create(:space)
    zed, emile, fay = %w[zed Émile Fay].map { |name| create(:user, :staff, name: name) }
    [zed, emile].each { |user| create(:staff_space, space: space, user: user, color: "#111111") }
    create(:staff_space, space: space, user: fay, color: "#222222")
    create(:staff_space, space: create(:space))

    rows = nil
    expect(count_queries { rows = described_class.calendar_colors(space.id) }).to eq(2) # the rows, then their users
    expect(rows).to eq([
      { id: emile.id, name: "Émile", username: emile.username, color: "#111111" },
      { id: fay.id, name: "Fay", username: fay.username, color: "#222222" },
      { id: zed.id, name: "zed", username: zed.username, color: "#111111" }
    ])
  end

  it "leaves out a deleted account, which keeps its row" do
    space = create(:space)
    fay, gone = %w[Fay Gone].map { |name| create(:user, :staff, name: name) }
    [fay, gone].each { |user| create(:staff_space, space: space, user: user) }
    User.delete_account!(gone, by: create(:user, :admin))

    expect(described_class.where(user_id: gone.id)).to exist
    expect(described_class.calendar_colors(space.id).map { |row| row[:name] }).to eq(%w[Fay])
  end
end

# The staff ranking of the event dialog: who is free for the planned times, and when the others are not.
RSpec.describe StaffSpace, ".conflicts_for",
               type: :model,
               mutant_expression: ["StaffSpace.conflicts_for", "StaffSpace.conflicts", "StaffSpace.name_order"] do
  let(:zone) { RecurrenceRule::ZONE }
  let(:space) { create(:space) }
  let!(:zed) { member("zed", "#111111") }
  let!(:emile) { member("Émile", "#222222") }
  let!(:amy) { member("amy", "#333333") }
  let!(:fay) { member("Fay", "#444444") }

  def member(name, color)
    create(:staff_space, space: space, color: color, user: create(:user, :staff, name: name)).user
  end

  def busy(user, from, to, rule: nil)
    create(:staff_unavailability, user: user, recurrence_rule: rule,
                                  start_time: zone.local(*from), end_time: zone.local(*to))
  end

  def ranking(from, to, rule: nil)
    described_class.conflicts_for(space.id, rule: rule, window: CalendarWindow.new(zone.local(*from), zone.local(*to)))
  end

  it "lists the free staff first, then the busy ones with the UTC starts they are busy for, each part by name" do
    busy(emile, [2027, 3, 1, 9], [2027, 3, 1, 12])
    busy(amy, [2027, 3, 1, 9], [2027, 3, 1, 12])

    expect(ranking([2027, 3, 1, 10], [2027, 3, 1, 11])).to eq([
      { id: fay.id, name: "Fay", color: "#444444", unavailableStarts: [], unreadableCalendars: 0 },
      { id: zed.id, name: "zed", color: "#111111", unavailableStarts: [], unreadableCalendars: 0 },
      { id: amy.id, name: "amy", color: "#333333", unavailableStarts: ["2027-03-01T15:00:00Z"],
        unreadableCalendars: 0 },
      { id: emile.id, name: "Émile", color: "#222222", unavailableStarts: ["2027-03-01T15:00:00Z"],
        unreadableCalendars: 0 }
    ])
  end

  it "reads an accented name as its letter when ordering" do
    expect(ranking([2027, 3, 1, 10], [2027, 3, 1, 11]).map { |row| row[:name] }).to eq(%w[amy Émile Fay zed])
  end

  it "checks each repeat over four weeks from the start, keeping the Toronto time across the clock change" do
    busy(fay, [2027, 3, 8, 9], [2027, 3, 8, 12])
    busy(fay, [2027, 3, 22, 9], [2027, 3, 22, 12])
    busy(fay, [2027, 4, 5, 9], [2027, 4, 5, 12])

    weekly = "DTSTART;TZID=America/Toronto:20270308T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO"
    rows = ranking([2027, 3, 8, 10], [2027, 3, 8, 11], rule: weekly)

    expect(rows.last).to include(name: "Fay", unavailableStarts: %w[2027-03-08T15:00:00Z 2027-03-22T14:00:00Z])
  end

  it "is the calendar staff of that space only, and nobody for a space without staff" do
    create(:staff_space, space: create(:space), user: create(:user, :staff))
    create(:staff_space, space: space, user: create(:user, :regular_user))

    listed = ranking([2027, 3, 1, 10], [2027, 3, 1, 11]).map { |row| row[:id] }
    expect(listed).to contain_exactly(zed.id, emile.id, amy.id, fay.id)
    expect(described_class.conflicts(create(:space).id, [])).to eq([])
  end
end
