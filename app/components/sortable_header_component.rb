# frozen_string_literal: true

# A column header that sorts its table: a th with a real button around the words and an arrow, so that a mouse and a
# keyboard both reach it. The arrow and aria-sort show which column is in use and which way. The column is the
# header's own place in its row, so no class or number is passed.
#
# The table needs the table-sort controller: TableComponent's sortable: true, or data-controller="table-sort" on a
# table written by hand. A date cell of a sorted column carries the date as UTC ISO 8601 in data-sort-as.
#
# label: the header's words. Required.
#
# A page may also pass the attributes and layout classes of ApplicationComponent; they go on the th.
class SortableHeaderComponent < ApplicationComponent
  def initialize(label, **attributes)
    super(**attributes)
    raise ArgumentError, "a sortable header needs a label" if label.blank?

    @label = label
  end

  private

  attr_reader :label
end
