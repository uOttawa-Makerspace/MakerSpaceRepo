# frozen_string_literal: true

# A striped data table that stays on the page on a narrow screen: below 1200px a table wider than its box
# scrolls inside it (app/javascript/stylesheets/table_scroll.scss). The block gives the thead and tbody.
# While the box scrolls, the table-scroll controller makes it a keyboard reachable region named by `name`;
# while it does not, it is a plain div.
#
# name:        what the table shows, read out by a screen reader on the scrolling box. Required.
# id:          the table's id, for scripts that look the table up by id (DataTables, "select all").
# sort_name:   the class sortTable and findSession (src/sorting.js) look the table up by.
# align:       :start or :center, the alignment of the cells' text.
# borders:     :rows (a line between rows) or :cells (every cell boxed, the admin lists).
# space_above: :none, :medium or :large.
# space_below: :normal or :large.
#
# A value outside these lists raises, so a typo shows up in the first spec or page that uses it.
class TableComponent < ViewComponent::Base
  ALIGN = { start: nil, center: "text-center" }.freeze
  BORDERS = { rows: nil, cells: "admin-table" }.freeze
  SPACE_ABOVE = { none: nil, medium: "mt-3", large: "mt-4" }.freeze
  SPACE_BELOW = { normal: nil, large: "mb-5" }.freeze

  # One class name, so that it cannot be used to pass styling in.
  SORT_NAME = /\A[a-z0-9]+(-[a-z0-9]+)*\z/

  def initialize(name:, id: nil, sort_name: nil, **looks)
    super()
    raise ArgumentError, "a table needs a name" if name.blank?

    @name = name
    @id = id
    @sort_name = checked_sort_name(sort_name)
    @looks = look_classes(**looks)
  end

  private

  attr_reader :name, :id

  def look_classes(borders: :rows, align: :start, space_above: :none, space_below: :normal)
    [BORDERS.fetch(borders), ALIGN.fetch(align), SPACE_ABOVE.fetch(space_above), SPACE_BELOW.fetch(space_below)]
  end

  def checked_sort_name(sort_name)
    return sort_name if sort_name.nil? || sort_name.match?(SORT_NAME)

    raise ArgumentError, "sort_name must be one class name, got #{sort_name.inspect}"
  end

  def classes
    [@sort_name, "table", "table-striped", *@looks].compact.join(" ")
  end
end
