# frozen_string_literal: true

# A redesigned page that people turn on for themselves, beside the look they had. Looks only: both show the same
# stored data. Kept in settings, one row for each person who chose ("new_look/<name>/user/<id>", "on" or "off")
# and one for everyone ("new_look/<name>/everyone"): "choose" (the default) leaves it to each person, "on" and
# "off" decide for all and keep what each person chose. Nothing else reads or writes these keys. Every write is
# one row claimed by its key (Setting.claim), so writing twice, or at the same moment, leaves one row.
class NewLook
  # Each look, and the day by which one of the two is to go.
  ENDS = { "calendar" => Date.new(2027, 2, 28) }.freeze
  NAMES = ENDS.keys.freeze
  STATES = %w[off choose on].freeze

  def initialize(name)
    @name = name.to_s
    raise ArgumentError, "unknown look #{name.inspect}" unless NAMES.include?(@name)
  end

  def ends_on = ENDS.fetch(@name)

  # Whether each person chooses for themselves, rather than an admin having decided for everyone.
  def choosable? = everyone == "choose"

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

  # Only what is on is turned off, so a row that says "off" is of a person who had the new look.
  def turn_off(user)
    Setting.claim(key("user/#{user.id}"), "off") if Setting.get(key("user/#{user.id}")) == "on"
  end

  def chosen_by?(user) = Setting.get(key("user/#{user.id}")) == "on"

  def key(of) = "new_look/#{@name}/#{of}"
end
