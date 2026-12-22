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
# href:      a String or nil; draws the badge as a link with the same looks and no underline. Only a path on this
#            site, or an http, https, mailto or tel address, is linked. Any other string (empty, "//another.site", or
#            a "javascript:" address a record holds) is drawn as a plain label: content from a record never becomes a
#            script and never breaks a page. Another class of value raises.
#
# A page may also pass the attributes and layout classes of ApplicationComponent (title, data, class: "ms-1").
# A kind, look, padding or option outside the lists raises, so a typo shows up in the first spec or page that uses it.
class BadgeComponent < ApplicationComponent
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

  # The addresses href may hold. A browser reads "//", "/\", and "/" before a tab or a line break, as another site.
  LINKABLE = %r{\A(?:/(?![/\\\t\r\n])|#|\?|https?://|mailto:|tel:)}i

  def initialize(text = nil, kind:, look: :solid, padding: nil, **options)
    href = checked_href(options.delete(:href))
    switches, attributes = options.partition { |name, _| SWITCHES.key?(name) }.map(&:to_h)
    super(**attributes)
    @text = text
    @href = href if href&.match?(LINKABLE)
    colour = choose("#{look} kind", choose("look", LOOKS, look), kind)
    @classes = class_list(colour, switches, choose("padding", PADDINGS, padding))
  end

  def call
    content_tag(@href ? :a : :span, @text || content, html_attributes(class: @classes, href: @href))
  end

  private

  def checked_href(href)
    return href if href.nil? || href.is_a?(String)

    raise ArgumentError, "#{self.class.name} takes a String or nil as href, not #{href.class}"
  end

  def class_list(colour, switches, padding)
    on = switches.filter_map { |name, wanted| SWITCHES.fetch(name) if wanted }
    underline = "text-decoration-none" if @href
    ["badge", colour, *on, padding, underline].compact.join(" ")
  end
end
