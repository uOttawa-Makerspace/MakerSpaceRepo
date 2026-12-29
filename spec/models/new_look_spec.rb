# frozen_string_literal: true

require "rails_helper"

RSpec.describe NewLook do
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

  it "refuses an unknown look, an unknown state and a person who is not saved" do
    expect { described_class.new(:kiosk) }.to raise_error(ArgumentError, "unknown look :kiosk")
    expect { look.everyone = :maybe }.to raise_error(ArgumentError, "unknown state :maybe")
    expect { look.choose(User.new, true) }.to raise_error(ArgumentError, "only a saved person can choose a look")
    expect(rows).to be_empty
  end
end
