# frozen_string_literal: true

# A redesigned page that people turn on for themselves, beside the look they had. Looks only: both show the same
# stored data. Kept in settings, one row for each person who chose ("new_look/<name>/user/<id>", "on" or "off")
# and one for everyone ("new_look/<name>/everyone"): "choose" (the default) leaves it to each person, "on" and
# "off" decide for all and keep what each person chose. Nothing else reads or writes these keys. Every write is
# one row claimed by its key (Setting.claim), so writing twice, or at the same moment, leaves one row.
class NewLook
  # Each look, and the day by which one of the two is to go. With the last look go: this class, LookChoosing,
  # NewLookHelper, the "New features" page and its menu link, the line and the refusal on the calendar page (with
  # the calendar controller's stay value), new-look.yml, new_look_switch.scss, and the options of SwitchComponent
  # that no other page uses by then (switch.scss with the :setting kind). calendar_new_look.scss and
  # admin_calendar_new_look.js, with the away list and event_look.ts they use, stay if the new look wins. The rows
  # in settings stay until the maintainers decide about them.
  ENDS = { "calendar" => Date.new(2027, 2, 28) }.freeze
  NAMES = ENDS.keys.freeze
  STATES = %w[off choose on].freeze

  # A row of the list of who has the look: the person, their state (:new, they have it; :went_back, they had it and
  # went back; :old) and since when (nil: they never chose). "Since" is the day of the person's own choice, or of the
  # decision while one is in force.
  Person = Data.define(:user, :state, :since) do
    def on? = state == :new
    def went_back? = state == :went_back
    # The place of the state in the list.
    def rank = RANKS.index(state)
  end
  RANKS = %i[new went_back old].freeze

  # The look an address names.
  def self.find(name)
    raise ActiveRecord::RecordNotFound, "unknown look #{name.inspect}" unless NAMES.include?(name)

    new(name)
  end

  attr_reader :name

  def initialize(name)
    @name = name.to_s
    raise ArgumentError, "unknown look #{name.inspect}" unless NAMES.include?(@name)
  end

  def ends_on = ENDS.fetch(@name)

  # Whether each person chooses for themselves, rather than an admin having decided for everyone.
  def choosable? = everyone == "choose"

  # Those who may open the page this is a look of: the admin calendar lets in admins who can sign in. An admin
  # locked for some minutes after wrong passwords is not listed meanwhile, though a session already open goes on.
  def people = User.usable_admins

  # Everyone of +people+ as a Person, by rank, then since when, then name. While an admin decided for everyone,
  # each has what was decided, since the decision.
  def roster
    state = everyone
    listed = state == "choose" ? as_each_chose : as_decided(state == "on")
    listed.sort_by.with_index { |row, place| [row.rank, row.since.to_f, place] }
  end

  # A person who never chose has the old look.
  def on_for?(user)
    case everyone
    when "on" then true
    when "off" then false
    else chosen_by?(user)
    end
  end

  def choose(user, on)
    raise ArgumentError, "only a saved person can choose a look" unless user.id

    on ? Setting.claim(key("user/#{user.id}"), "on") : turn_off(user)
  end

  def everyone = Setting.get(key("everyone")).presence_in(STATES) || "choose"

  def everyone=(state)
    raise ArgumentError, "unknown state #{state.inspect}" unless STATES.include?(state)

    Setting.claim(key("everyone"), state)
  end

  private

  def as_each_chose
    people_with_rows.map { |user, row| Person.new(user:, state: state_of(row), since: chosen_at(row)) }
  end

  def as_decided(on)
    since = Setting.find_by(key: key("everyone")).updated_at
    people_with_rows.map { |user, row| Person.new(user:, state: on ? :new : state_while_off(row), since:) }
  end

  # Setting.claim adds a row before it writes its value: until then the person has chosen nothing.
  def chosen_at(row) = (row.updated_at if row&.value)

  def state_of(row) = { "on" => :new, "off" => :went_back }.fetch(row&.value, :old)

  # Nobody has the look, so only those who had turned it off themselves went back.
  def state_while_off(row) = row&.value == "off" ? :went_back : :old

  # Each of +people+, by name, with their own row, nil when they never chose.
  def people_with_rows
    users = people.by_name
    rows = Setting.where(key: users.map { |user| key("user/#{user.id}") }).index_by(&:key)
    users.map { |user| [user, rows[key("user/#{user.id}")]] }
  end

  # Only what is on is turned off, so a row that says "off" is of a person who had the new look.
  def turn_off(user)
    Setting.claim(key("user/#{user.id}"), "off") if Setting.get(key("user/#{user.id}")) == "on"
  end

  def chosen_by?(user) = Setting.get(key("user/#{user.id}")) == "on"

  def key(of) = "new_look/#{@name}/#{of}"
end
