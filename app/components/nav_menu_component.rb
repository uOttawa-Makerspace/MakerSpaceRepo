# frozen_string_literal: true

# A menu of the header bars (Bootstrap "dropdown"): the item of a bar that opens a list of links, buttons and
# dividers under it. Add the entries in the block, in the order they are listed:
#   menu.with_link(text, href, **options of link_to)
#   menu.with_button(text, path, method:, params:)   a form that posts
#   menu.with_divider
# A menu without entries is not drawn, so a header may leave each entry to its own role condition.
#
# label: the text of the link that opens the menu. menu.with_picture gives, in its place, a picture with a name
#        beside it; the class navbar-username writes the name as typed, not in the bar's capitals.
# id:    the link's id, which names the list for a screen reader.
# href:  where the link goes without the script, or nil.
# align: :start or :end, the side of the link the list lines up with.
# bar:   :main, the bar at the top, or :area, the bar of one area below it, which has less room.
# An unknown align or bar raises.
class NavMenuComponent < ApplicationComponent
  SPACING = { main: "px-xl-1 px-xxxl-2", area: "px-xl-1 px-xxl-2" }.freeze
  PICTURE_CLASSES = "d-flex align-items-center gap-1"

  renders_one :picture

  renders_many :items, types: {
    link: {
      renders: ->(text, href, **options) { link_to text, href, **options, class: "dropdown-item" },
      as: :link
    },
    button: {
      renders: ->(text, path, **options) { button_to text, path, **options, class: "dropdown-item" },
      as: :button
    },
    divider: { renders: -> { tag.div class: "dropdown-divider" }, as: :divider }
  }

  def initialize(id:, label: nil, href: "#", align: :start, bar: :main, **attributes) # rubocop:disable Metrics/ParameterLists
    super(**attributes)
    @id = id
    @label = label
    @href = href
    @align = choose(:align, LinkMenuComponent::ALIGN, align)
    @spacing = choose(:bar, SPACING, bar)
  end

  def render?
    items?
  end

  private

  attr_reader :id, :label, :href

  def toggle_attributes
    { class: class_names("nav-link dropdown-toggle", @spacing, "text-nowrap", PICTURE_CLASSES => picture?),
      href:, id:, role: "button",
      data: { bs_toggle: "dropdown" }, aria: { haspopup: "true", expanded: "false" } }
  end

  def menu_classes
    class_names("dropdown-menu", @align)
  end
end
