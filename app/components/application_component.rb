# frozen_string_literal: true

# The base of the shared components. It lets a page adjust a component's element the way it would a plain tag,
# while the look stays with the component's own named options.
#
# A page may pass id, title, role, data, aria, tabindex, target, rel and class. class takes what class_names takes
# and is for layout only: where the element sits (margin, display, flex and grid placement, position, float, width,
# height) and text-truncate. A colour, border, padding or text size is an option of the component. A script or a spec
# finds an element by data:, not by a class. Any other argument raises, so a misspelt option never reaches the HTML.
#
# A subclass hands what it does not take itself to super, and builds its element with html_attributes.
class ApplicationComponent < ViewComponent::Base
  ATTRIBUTES = %i[id title role data aria tabindex target rel class].freeze

  # Stimulus reads these data keys as lists, so the page's value is added to the component's own.
  JOINED_DATA = %w[controller action].freeze

  # xxxl is the app's own breakpoint (entrypoints/application.scss).
  breakpoint = "(?:sm|md|lg|xl|xxl|xxxl)"
  at = "(?:#{breakpoint}-)?"

  # The layout utilities of Bootstrap, as this app builds it.
  LAYOUT_CLASS = /\A(?:
    m[tbsexy]?-#{at}(?:n?[1-5]|0|auto) |
    d-(?:(?:#{breakpoint}|print)-)?
      (?:none|inline|inline-block|inline-flex|inline-grid|block|grid|flex|table|table-row|table-cell) |
    col | col-#{breakpoint} | col-#{at}(?:[1-9]|1[0-2]|auto) |
    offset-(?:[1-9]|1[01]) | offset-#{breakpoint}-(?:[0-9]|1[01]) |
    order-#{at}(?:[0-5]|first|last) |
    align-self-#{at}(?:auto|start|end|center|baseline|stretch) |
    flex-#{at}(?:fill|grow-[01]|shrink-[01]|row|row-reverse|column|column-reverse|wrap|nowrap|wrap-reverse) |
    float-#{at}(?:start|end|none) |
    position-(?:static|relative|absolute|fixed|sticky) |
    (?:top|bottom|start|end)-(?:0|50|100) |
    translate-middle(?:-[xy])? |
    [wh]-(?:25|50|75|100|auto) |
    text-truncate
  )\z/x

  def initialize(**attributes)
    super()
    check_names(attributes.keys)
    @attributes = attributes.merge(class: layout_classes(attributes[:class]))
  end

  private

  # What the page passed, merged with the element's own attributes. The component's own values are never lost:
  # classes are joined, data and aria are merged key by key, and anything else of its own wins.
  def html_attributes(**own)
    merged = @attributes.merge(own.compact) { |name, passed, mine| merge_values(name, passed, mine) }
    merged.merge(class: [own[:class], *@attributes[:class]].compact.join(" ").presence).compact
  end

  def merge_values(name, passed, mine)
    return mine unless mine.is_a?(Hash)

    dasherized(passed).merge(dasherized(mine)) do |key, theirs, ours|
      name == :data && JOINED_DATA.include?(key) ? [ours, theirs].compact_blank.join(" ") : ours
    end
  end

  # Keys as the tag helpers write them, so that two spellings of one attribute meet. A nil value is no value.
  def dasherized(values) = values.to_h.compact.transform_keys { |key| key.to_s.dasherize }

  # The value of a named option, from the list of those the component knows.
  def choose(option, list, value)
    list.fetch(value) do
      raise KeyError, "#{self.class.name} has no #{option} #{value.inspect}. " \
                      "It knows #{list.keys.map(&:inspect).join(', ')}."
    end
  end

  def check_names(names)
    unknown = names - ATTRIBUTES
    return if unknown.empty?

    raise ArgumentError, "#{self.class.name} takes no #{unknown.join(', ')}. Its own options are listed in its " \
                         "class comment, and a page may also pass #{ATTRIBUTES.join(', ')}."
  end

  def layout_classes(value)
    class_names(value).split.each { |name| check_layout(name) }
  end

  def check_layout(name)
    return if name.match?(LAYOUT_CLASS)

    raise ArgumentError, "#{name.inspect} is not a layout class for #{self.class.name}. A colour, border, padding " \
                         "or text size is a named option, not a class: the class comment of #{self.class.name} " \
                         "lists its options; add one if none fits. A class that only places the element goes in " \
                         "ApplicationComponent::LAYOUT_CLASS. A script or a spec finds an element by data:, not " \
                         "by a class."
  end
end
