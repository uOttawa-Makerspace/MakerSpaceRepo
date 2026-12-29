# frozen_string_literal: true

require "rails_helper"

RSpec.describe NewLook do
  include ActiveSupport::Testing::TimeHelpers

  subject(:look) { described_class.new(:calendar) }

  let(:user) { create(:user, :admin) }
  let(:other) { create(:user, :admin) }

  def rows = Setting.where("key LIKE 'new_look/%'").order(:key).pluck(:key, :value)

  it "is off for a person who never chose, and for a guest" do
    expect(look.on_for?(user)).to be(false)
    expect(look.on_for?(User.new)).to be(false)
    expect(look.everyone).to eq("choose")
  end

  it "keeps one row for each person who chose, however often they choose" do
    look.choose(user, true)
    look.choose(user, true)

    expect(look.on_for?(user)).to be(true)
    expect(look.on_for?(other)).to be(false)
    expect(rows).to eq([["new_look/calendar/user/#{user.id}", "on"]])

    look.choose(user, false)
    expect(look.on_for?(user)).to be(false)
    expect(rows).to eq([["new_look/calendar/user/#{user.id}", "off"]])
  end

  it "keeps no row when a person who never turned it on turns it off" do
    look.choose(user, false)

    expect(rows).to be_empty
  end

  it "has a day by which the old look goes, and leaves people to choose unless an admin decided" do
    expect(look.ends_on).to eq(Date.new(2027, 2, 28))
    expect(look).to be_choosable

    %w[on off].each do |state|
      look.everyone = state
      expect(look).not_to be_choosable
    end
  end

  it "takes a row that is already there, as a second writer of the same moment would" do
    Setting.create!(key: "new_look/calendar/user/#{user.id}", value: "off")

    look.choose(user, true)

    expect(rows).to eq([["new_look/calendar/user/#{user.id}", "on"]])
  end

  it "is off for all while off for everyone, and keeps what each person chose" do
    look.choose(user, true)
    look.everyone = "off"

    expect(look.on_for?(user)).to be(false)
    look.everyone = "choose"
    expect(look.on_for?(user)).to be(true)
  end

  it "is on for all while on for everyone, whatever a person chose" do
    look.choose(user, false)
    look.everyone = "on"

    expect(look.on_for?(user)).to be(true)
    expect(look.on_for?(other)).to be(true)
    look.everyone = "choose"
    expect(look.on_for?(user)).to be(false)
  end

  it "leaves it to each person when what is kept for everyone is unknown, and is off for an unknown choice" do
    Setting.create!(key: "new_look/calendar/everyone", value: "maybe")
    Setting.create!(key: "new_look/calendar/user/#{user.id}", value: "maybe")
    look.choose(other, true)

    expect(look.everyone).to eq("choose")
    expect(look.on_for?(user)).to be(false)
    expect(look.on_for?(other)).to be(true)
  end

  it "does not take somebody with an unknown choice for one who went back when they turn it off" do
    Setting.create!(key: "new_look/calendar/user/#{user.id}", value: "maybe")

    look.choose(user, false)

    expect(rows).to eq([["new_look/calendar/user/#{user.id}", "maybe"]])
    expect(look.roster.map(&:state)).to eq([:old])
  end

  # Setting.claim adds the key before it writes the value, so a list can be read between the two
  it "lists a person whose row has no value yet as never switched" do
    Setting.create!(key: "new_look/calendar/user/#{user.id}", value: nil)

    expect(look.roster.map { |person| [person.user, person.state, person.since] }).to eq([[user, :old, nil]])
  end

  describe "the list of people" do
    # made in another order than the list shows them
    let!(:olaf) { create(:user, :admin, name: "Olaf Never") }
    let!(:gina) { create(:user, :admin, name: "Gina Never") }
    let!(:bruno) { create(:user, :admin, name: "Bruno Back") }
    let!(:violet) { create(:user, :admin, name: "Violet New") }
    let!(:tessa) { create(:user, :admin, name: "Tessa New") }

    before do
      travel_to(Time.zone.local(2027, 3, 9, 12)) { [tessa, bruno].each { |person| look.choose(person, true) } }
      travel_to(Time.zone.local(2027, 3, 11, 12)) { look.choose(violet, true) }
      travel_to(Time.zone.local(2027, 3, 12, 12)) { look.choose(bruno, false) }
    end

    def list = look.roster.map { |person| [person.user.name, person.state, person.since&.to_date&.day] }

    it "holds who has the new look first, then who went back, then the others by name, each with since when" do
      expect(list).to eq([["Tessa New", :new, 9], ["Violet New", :new, 11], ["Bruno Back", :went_back, 12],
                          ["Gina Never", :old, nil], ["Olaf Never", :old, nil]])
      expect(look.roster.map(&:on?)).to eq([true, true, false, false, false])
      expect(look.roster.map(&:went_back?)).to eq([false, false, true, false, false])
    end

    it "shows what people have, and since the decision, while an admin decided for everyone" do
      travel_to(Time.zone.local(2027, 3, 20, 12)) { look.everyone = "off" }

      expect(list).to eq([["Bruno Back", :went_back, 20], ["Gina Never", :old, 20], ["Olaf Never", :old, 20],
                          ["Tessa New", :old, 20], ["Violet New", :old, 20]])

      travel_to(Time.zone.local(2027, 3, 21, 12)) { look.everyone = "on" }

      expect(list.map { |_, state, since| [state, since] }.uniq).to eq([[:new, 21]])
    end

    it "says the day of each person's own choice again once people choose again" do
      travel_to(Time.zone.local(2027, 3, 20, 12)) { look.everyone = "off" }
      travel_to(Time.zone.local(2027, 3, 22, 12)) { look.everyone = "choose" }

      expect(list.first(3)).to eq([["Tessa New", :new, 9], ["Violet New", :new, 11], ["Bruno Back", :went_back, 12]])
    end

    it "puts who chose first before who chose later, whatever their names" do
      travel_to(Time.zone.local(2027, 3, 8, 12)) { look.choose(gina, true) }
      travel_to(Time.zone.local(2027, 3, 13, 12)) { look.choose(olaf, true) }

      expect(look.roster.first(4).map { |person| person.user.name })
        .to eq(["Gina Never", "Tessa New", "Violet New", "Olaf Never"])
    end

    it "puts who chose first before who chose later within the same second" do
      second = Time.zone.local(2027, 3, 13, 12)
      travel_to(second + 0.75, with_usec: true) { look.choose(gina, true) }
      travel_to(second + 0.25, with_usec: true) { look.choose(olaf, true) }

      expect(look.roster.map { |person| person.user.name })
        .to start_with("Tessa New", "Violet New", "Olaf Never", "Gina Never")
    end

    it "lists somebody with an unknown choice after those who never chose" do
      Setting.create!(key: "new_look/calendar/user/#{gina.id}", value: "maybe")

      expect(look.roster.last(2).map { |person| person.user.name }).to eq(["Olaf Never", "Gina Never"])
    end

    # many, and every other one switched, so that a sort that does not keep the order of equals would show
    it "keeps those of one state and one moment by name" do
      names = (1..60).map { |n| format("Zed %02d", n) }
      people = names.shuffle(random: Random.new(1)).map { |name| create(:user, :admin, name: name) }
      switched = people.select { |person| person.name[-2..].to_i.odd? }
      travel_to(Time.zone.local(2027, 3, 13, 12)) { switched.each { |person| look.choose(person, true) } }

      odd, even = names.partition { |name| name[-2..].to_i.odd? }
      expect(look.roster.map { |person| person.user.name }.grep(/Zed/)).to eq(odd + even)
    end

    it "holds only the admins who can open the calendar, and leaves the rows of the others as they are" do
      create(:user, :staff)
      create(:user, :regular_user)
      stored = rows
      tessa.update_columns(deleted: true)
      violet.update_columns(role: "staff")
      User.where(id: bruno.id).update_all(deactivated_at: Time.current)

      expect(look.roster.map { |person| person.user.name }).to eq(["Gina Never", "Olaf Never"])
      expect(rows).to eq(stored)
    end

    it "leaves out an admin who is locked, by wrong passwords for some minutes or by an admin" do
      travel_to(Time.zone.local(2027, 3, 15, 12)) do
        tessa.lock_account!
        violet.update_columns(locked: true, locked_until: nil)

        expect(look.roster.map { |person| person.user.name }).to eq(["Bruno Back", "Gina Never", "Olaf Never"])
      end

      travel_to(Time.zone.local(2027, 3, 16, 12)) do
        expect(look.roster.map { |person| person.user.name }).to include("Tessa New")
      end
    end
  end

  it "finds a look by its name, and nothing by another" do
    expect(described_class.find("calendar").name).to eq("calendar")
    expect { described_class.find("kiosk") }.to raise_error(ActiveRecord::RecordNotFound, 'unknown look "kiosk"')
  end

  it "refuses an unknown look, an unknown state and a person who is not saved" do
    expect { described_class.new(:kiosk) }.to raise_error(ArgumentError, "unknown look :kiosk")
    expect { look.everyone = :maybe }.to raise_error(ArgumentError, "unknown state :maybe")
    expect { look.choose(User.new, true) }.to raise_error(ArgumentError, "only a saved person can choose a look")
    expect(rows).to be_empty
  end
end
