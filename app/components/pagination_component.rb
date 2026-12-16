# frozen_string_literal: true

# The page bar under or over a paged list: an optional "Displaying 1 - 20 of 45 <noun>" line and pagy's
# Bootstrap page links. The links appear only when the list has more than one page; the line appears
# whenever a noun is given and the list has records. Renders nothing when there is neither.
#
# The page parameter is the one the pagy object was made with (`pagy(scope, page_key: "page_all")`); pass
# +page_key+ only to override it.
class PaginationComponent < ViewComponent::Base
  def initialize(pagy:, noun: nil, page_key: nil)
    super()
    @pagy = pagy
    @noun = noun
    @page_key = page_key
  end

  def render?
    summary? || links?
  end

  private

  attr_reader :pagy, :noun, :page_key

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
    options = page_key ? { page_key: page_key } : {}
    pagy.series_nav(:bootstrap, **options, aria_label: t("pagination.label"))
  end
end
