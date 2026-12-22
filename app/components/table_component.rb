# frozen_string_literal: true

# A striped data table that stays on the page on a narrow screen: below 1200px a table wider than its box
# scrolls inside it (app/javascript/stylesheets/table_scroll.scss). The block gives the thead and tbody.
# While the box scrolls, the table-scroll controller makes it a keyboard reachable region named by `name`;
# while it does not, it is a plain div.
#
# name:        what the table shows, read out by a screen reader on the scrolling box. Required.
# id:          the table's id, for scripts that look the table up by id (DataTables, "select all").
# sort_name:   the class sortTable and findSession (src/sorting.js) look the table up by.
# sortable:    true puts the table-sort controller on the table, for SortableHeaderComponent's headers.
# align:       :start or :center, the alignment of the cells' text.
# kind:        :plain (a line between rows) or :admin_list (every cell boxed, the lists of the admin area).
#
# A page may also pass the attributes and layout classes of ApplicationComponent. They go on the box around the
# table, so a margin or d-none moves or hides the whole thing; id: is the table's own, as above. role, tabindex and
# an aria label are refused: the script writes them on the box while it scrolls and removes them afterwards.
#
# A value outside these lists raises, so a typo shows up in the first spec or page that uses it.
class TableComponent < ApplicationComponent
  ALIGN = { start: nil, center: "text-center" }.freeze
  KINDS = { plain: nil, admin_list: "admin-table" }.freeze
  SORTING = { false => {}, true => { controller: "table-sort" } }.freeze

  # One class name, so that it cannot be used to pass styling in.
  SORT_NAME = /\A[a-z0-9]+(-[a-z0-9]+)*\z/

  def initialize(name:, sort_name: nil, sortable: false, align: :start, kind: :plain, id: nil, **attributes) # rubocop:disable Metrics/ParameterLists
    super(**attributes)
    raise ArgumentError, "a table needs a name" if name.blank?

    refuse_script_attributes(attributes)

    @name = name
    @id = id
    @sort_name = checked_sort_name(sort_name)
    @table_data = choose("sortable", SORTING, sortable)
    @looks = [choose("kind", KINDS, kind), choose("align", ALIGN, align)]
  end

  private

  attr_reader :name, :id, :table_data

  def refuse_script_attributes(attributes)
    labels = attributes[:aria].to_h.stringify_keys.values_at("label", "labelledby")
    return if [*attributes.values_at(:role, :tabindex), *labels].compact.empty?

    raise ArgumentError, "#{self.class.name} names its box and makes it reachable itself: " \
                         "do not pass role, tabindex or an aria label"
  end

  def checked_sort_name(sort_name)
    return sort_name if sort_name.nil? || sort_name.match?(SORT_NAME)

    raise ArgumentError, "sort_name must be one class name, got #{sort_name.inspect}"
  end

  def classes
    [@sort_name, "table", "table-striped", *@looks].compact.join(" ")
  end
end
