# frozen_string_literal: true

# A round coloured spot with an icon in it, beside a number, a heading or a message. The icon is decoration and is
# hidden from screen readers: the words beside it say what it means.
# Styles: app/javascript/stylesheets/icon_circle.scss.
#
# icon:       the Font Awesome name, such as "fa-coins". Another form raises.
# kind:       what the colour means, named as in BadgeComponent: :neutral, :accent, :info, :success or :warning.
# look:       :soft (a pale fill), :solid (the kind's colour, filled; :info and :success) or :muted (grey;
#             :neutral only).
# size:       :medium (beside a number or a message), :small (beside a card's heading), :large (alone above the
#             message of an empty list), :row (beside a name in a table row) or :compact (a tighter table row,
#             with a smaller icon).
# icon_style: :solid or :regular (the outlined drawing).
#
# A page may also pass the attributes and layout classes of ApplicationComponent (class: "mb-3").
class IconCircleComponent < ApplicationComponent
  LOOKS = {
    soft: {
      neutral: "bg-secondary-subtle text-body-secondary",
      accent: "bg-primary-subtle text-primary",
      info: "bg-info-subtle text-info-emphasis",
      success: "bg-success-subtle text-success",
      warning: "bg-warning-subtle text-warning"
    },
    solid: {
      info: "bg-info text-white",
      success: "bg-success text-white"
    },
    muted: {
      neutral: "bg-body-secondary text-body-secondary"
    }
  }.freeze

  # [the circle's display, its own classes, the icon's classes]
  SIZES = {
    small: ["d-flex", "p-2 fs-5", nil],
    medium: ["d-flex", "p-3 fs-4", nil],
    large: ["d-inline-flex", "p-4 fs-1", nil],
    row: ["d-flex", "icon-circle-row", nil],
    compact: ["d-flex", "icon-circle-compact", "small"]
  }.freeze

  ICON_STYLES = { solid: "fa-solid", regular: "fa-regular" }.freeze

  ICON_NAME = /\Afa-[a-z0-9]+(?:-[a-z0-9]+)*\z/

  # One keyword per option.
  def initialize(icon, kind:, look: :soft, size: :medium, icon_style: :solid, **attributes) # rubocop:disable Metrics/ParameterLists
    super(**attributes)
    colour = choose("#{look} kind", choose("look", LOOKS, look), kind)
    display, own_size, icon_size = choose("size", SIZES, size)
    @classes = "rounded-circle #{colour} #{display} align-items-center justify-content-center #{own_size} flex-shrink-0"
    @icon_classes = [choose("icon style", ICON_STYLES, icon_style), checked_icon(icon), icon_size].compact.join(" ")
  end

  def call
    content_tag(:div, content_tag(:i, nil, class: @icon_classes, aria: { hidden: true }),
                html_attributes(class: @classes))
  end

  private

  def checked_icon(icon)
    return icon if ICON_NAME.match?(icon.to_s)

    raise ArgumentError, "#{self.class.name} takes a Font Awesome name such as \"fa-coins\" as icon, " \
                         "not #{icon.inspect}"
  end
end
