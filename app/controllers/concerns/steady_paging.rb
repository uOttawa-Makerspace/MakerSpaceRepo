# frozen_string_literal: true

# Paging in a fixed order. PostgreSQL returns rows that tie in a list's order (projects with the same number of
# likes) in no set order, so between two pages one row could show twice and another never. A list read from the
# database therefore ends its order with the id, newest first.
module SteadyPaging
  include Pagy::Method

  protected

  def pagy(list, **)
    list = list.order(id: :desc) if list.is_a?(ActiveRecord::Relation)
    super(list, **)
  end
end
