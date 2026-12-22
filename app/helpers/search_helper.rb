# frozen_string_literal: true

module SearchHelper
  # The name of a category filter (Category::FILTERS) in the page's language.
  def category_filter_name(slug)
    t("search.explore.categories.#{slug.tr('-/', '__')}")
  end
end
