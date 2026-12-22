# frozen_string_literal: true

# A card that shows one number (or a short text) with what it counts and a round icon. It reads as "label: value",
# and is not a heading. The column it sits in is the page's.
#
# label:         what is counted, a short text. A plain string is escaped; only markup marked safe is kept.
# value:         a number or a short text. A plain string is escaped; only markup marked safe is kept.
# icon:          the Font Awesome name of the icon, as IconCircleComponent takes it.
# kind:          the icon's colour, a soft kind of IconCircleComponent: :neutral, :accent, :info, :success or
#                :warning.
# icon_style:    :solid or :regular.
# value_kind:    the value's colour: :neutral (the text colour), :success or :warning.
# icon_position: :after (after the words, at every width) or :above_on_phone (on a narrow screen the icon sits
#                above the words, for two cards to a row).
#
# A page may also pass the attributes and layout classes of ApplicationComponent; they go on the card.
class StatCardComponent < ApplicationComponent
  VALUE_KINDS = { neutral: "text-body-emphasis", success: "text-success", warning: "text-warning-emphasis" }.freeze

  ICON_POSITIONS = {
    after: "align-items-center justify-content-between",
    above_on_phone: "flex-column-reverse flex-sm-row align-items-start align-items-sm-center justify-content-between"
  }.freeze

  # One keyword per part of the card.
  def initialize(label:, value:, icon:, kind:, icon_style: :solid, value_kind: :neutral, icon_position: :after, # rubocop:disable Metrics/ParameterLists
                 **attributes)
    super(**attributes)
    @label = label
    @value = value
    @icon_circle = IconCircleComponent.new(icon, kind: kind, icon_style: icon_style)
    @value_class = choose("value kind", VALUE_KINDS, value_kind)
    @position_class = choose("icon position", ICON_POSITIONS, icon_position)
  end

  private

  attr_reader :label, :value, :icon_circle, :value_class, :position_class
end
