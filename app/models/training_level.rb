# frozen_string_literal: true

# The training levels, lowest first, as they are stored on certifications, training sessions,
# proficient projects and their sessions, learning modules and exam questions. Learning modules,
# proficient projects and training requirements may be "General" instead, which is no level and
# has no rank. Each level also has the look it is shown with.
module TrainingLevel
  ALL = %w[Beginner Intermediate Advanced].freeze
  GENERAL = "General"
  WITH_GENERAL = [GENERAL, *ALL].freeze

  # The roman numeral on the level's badge, its medal image, and the icon and colour of its status label.
  LOOKS = {
    "Beginner" => { numeral: "I", medal: "bronze", icon: "🦆", color: "green" },
    "Intermediate" => { numeral: "II", medal: "silver", icon: "🦩", color: "#969600" },
    "Advanced" => { numeral: "III", medal: "golden", icon: "🦅", color: "red" }
  }.freeze

  module_function

  # The levels as enum values, keyed by their lower-case names (beginner: "Beginner").
  def enum_values = ALL.index_by { |level| level.downcase.to_sym }

  # The level's place in the order, Beginner first; nil for General or anything that is not a level.
  def rank(level) = ALL.index(level)

  # The highest level among the given ones, or nil when none is a level.
  def highest(levels) = ALL.reverse.find { |level| levels.include?(level) }

  # Every level from Beginner up to the given one; Beginner alone when it is not a level.
  def up_to(level) = ALL.first(rank(level).to_i + 1)

  # The level to work towards after the given one: Beginner after none (or anything that is not a
  # level), nothing after Advanced.
  def after(level) = rank(level) ? ALL[rank(level) + 1] : ALL.first

  # The level in the current language; anything that is not a level as it is stored, and no level as blank.
  def label(level)
    return "" if level.blank?

    I18n.t(level.downcase, scope: "learning_area.levels", default: level)
  end

  # The icon and colour of the level's status label, or nil when it is not a level.
  def status_look(level) = LOOKS[level]&.slice(:icon, :color)

  # The roman numeral on the level's badge. General, a missing level or anything else shows the top numeral.
  def numeral(level) = LOOKS.dig(level, :numeral) || "III"

  # The name of the level's medal image; "none" when it is not a level.
  def medal(level) = LOOKS.dig(level, :medal) || "none"
end
