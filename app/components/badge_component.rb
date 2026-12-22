# frozen_string_literal: true

# A short label that shows a state or a count (Bootstrap "badge"). The text is the argument, or the block when it
# holds more than one value (an icon and its words). A plain string is escaped; only markup marked safe is kept.
#
# kind:      what the label means, one of KINDS.
# look:      :solid (the kind's colour, filled), :soft (a pale fill with a border in the kind's colour) or
#            :muted (grey with a border, for a category or a detail that is not a state; :neutral only).
# pill:      rounded ends.
# small:     the smaller text size.
# uppercase: capitals.
# icon:      centres an icon and its words on one line, with a gap between them.
# padding:   nil (Bootstrap's), :medium or :large.
#
# A kind, look or padding outside the lists raises, so a typo shows up in the first spec or page that uses it.
# Spacing around the badge belongs to the page: there is no way to pass a class.
class BadgeComponent < ViewComponent::Base
  KINDS = %i[neutral accent info success warning danger].freeze

  LOOKS = {
    solid: {
      neutral: "text-bg-secondary",
      accent: "text-bg-primary",
      info: "text-bg-info",
      success: "text-bg-success",
      warning: "text-bg-warning",
      danger: "text-bg-danger"
    },
    soft: {
      neutral: "bg-secondary-subtle text-body-secondary border border-secondary-subtle",
      accent: "bg-primary-subtle text-primary border border-primary-subtle",
      info: "bg-info-subtle text-info-emphasis border border-info-subtle",
      success: "bg-success-subtle text-success border border-success-subtle",
      warning: "bg-warning-subtle text-warning-emphasis border border-warning-subtle",
      danger: "bg-danger-subtle text-danger border border-danger-subtle"
    },
    muted: {
      neutral: "bg-body-secondary text-body-secondary border border-secondary-subtle"
    }
  }.freeze

  PADDINGS = { nil => nil, :medium => "py-1 px-2", :large => "px-3 py-2" }.freeze

  # The on/off options, in the order their classes are written.
  SWITCHES = {
    pill: "rounded-pill",
    small: "small",
    uppercase: "text-uppercase",
    icon: "d-inline-flex align-items-center gap-1"
  }.freeze

  def initialize(text = nil, kind:, look: :solid, padding: nil, **switches)
    super()
    unknown = switches.keys - SWITCHES.keys
    raise ArgumentError, "unknown option #{unknown.join(', ')}" if unknown.any?

    @text = text
    on = SWITCHES.filter_map { |name, classes| classes if switches[name] }
    @classes = ["badge", LOOKS.fetch(look).fetch(kind), *on, PADDINGS.fetch(padding)].compact.join(" ")
  end

  def call
    tag.span(@text || content, class: @classes)
  end
end
