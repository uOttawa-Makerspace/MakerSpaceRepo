# frozen_string_literal: true

# The page bar under or over a paged list: an optional "Displaying 1 - 20 of 45 <noun>" line and pagy's
# Bootstrap page links. The links appear only when the list has more than one page; the line appears
# whenever a noun is given and the list has records. Renders nothing when there is neither.
#
# The page parameter is the one the pagy object was made with (`pagy(scope, page_key: "page_all")`).
class PaginationComponent < ViewComponent::Base
  def initialize(pagy:, noun: nil)
    super()
    @pagy = pagy
    @noun = noun
  end

  def render?
    summary? || links?
  end

  private

  attr_reader :pagy, :noun

  def links?
    pagy.present? && pagy.pages > 1
  end

  def summary?
    noun.present? && pagy.present? && pagy.count.positive?
  end

  def summary
    t("pagination.displaying_html", from: pagy.from, to: pagy.to, total: pagy.count, noun: noun)
  end

  def links
    pagy.series_nav(:bootstrap, aria_label: t("pagination.label"))
  end
end
