# frozen_string_literal: true

# A short label that shows a state or a count (Bootstrap "badge"). The text is the argument, or the block when it
# holds more than one value (an icon and its words). A plain string is escaped; only markup marked safe is kept.
#
# kind:      what the label means: :neutral, :accent, :info, :success, :warning or :danger. Every kind is drawn
#            solid and soft, also where no page uses that pair yet.
# look:      :solid (the kind's colour, filled), :soft (a pale fill with a border in the kind's colour) or
#            :muted (grey with a border, for a category or a detail that is not a state; :neutral only).
# pill:      rounded ends.
# small:     the smaller text size.
# uppercase: capitals.
# aligned:   lays the content out in one centred line with a gap between its parts (an icon and its words).
# padding:   nil (Bootstrap's), :medium or :large.
#
# A kind, look, padding or option outside the lists raises, so a typo shows up in the first spec or page that uses it.
# Spacing around the badge belongs to the page: there is no way to pass a class.
class BadgeComponent < ViewComponent::Base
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

  # The classes each on/off option adds.
  SWITCHES = {
    pill: "rounded-pill",
    small: "small",
    uppercase: "text-uppercase",
    aligned: "d-inline-flex align-items-center gap-1"
  }.freeze

  def initialize(text = nil, kind:, look: :solid, padding: nil, **switches)
    super()
    @text = text
    on = switches.filter_map { |name, wanted| SWITCHES.fetch(name).then { |classes| classes if wanted } }
    @classes = ["badge", LOOKS.fetch(look).fetch(kind), *on, PADDINGS.fetch(padding)].compact.join(" ")
  end

  def call
    tag.span(@text || content, class: @classes)
  end
end
