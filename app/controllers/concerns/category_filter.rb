# frozen_string_literal: true

# The category filter of a repository listing (?category=slug, or ?category[]=slug for several).
module CategoryFilter
  extend ActiveSupport::Concern

  included { helper_method :filtered_categories }

  private

  # The categories of Category::FILTERS that the filter is applying.
  def filtered_categories
    Category::FILTERS & requested_categories.map { |name| ProjectLabel.slug(name) }
  end

  # The repositories filed under any of the requested categories, or all of them without a filter. Values that are
  # not text are ignored.
  def in_requested_categories(scope)
    return scope if params[:category].blank?

    scope.filed_under(requested_categories)
  end

  def requested_categories
    Array.wrap(params[:category]).grep(String)
  end
end
