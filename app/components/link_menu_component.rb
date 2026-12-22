# frozen_string_literal: true

# A button showing the chosen value, which opens a list of links (Bootstrap "dropdown"): the sort and filter
# menus of a list page. Each link is added with `menu.with_link(text, href, current: true or false)`; the current
# one is marked for the eye and for a screen reader.
#
# label: the button's text.
# id:    the button's id, which names the list for a screen reader.
# align: :start or :end, the side of the button the list lines up with. An unknown value raises.
class LinkMenuComponent < ViewComponent::Base
  ALIGNS = { start: nil, end: "dropdown-menu-end" }.freeze

  renders_many :links, lambda { |text, href, current: false|
    link_to text, href, class: ["dropdown-item", ("active" if current)], aria: { current: ("true" if current) }
  }

  def initialize(label:, id:, align: :end)
    super()
    @label = label
    @id = id
    @align = ALIGNS.fetch(align)
  end

  private

  attr_reader :label, :id

  def menu_classes
    ["dropdown-menu", "shadow", @align].compact.join(" ")
  end
end
