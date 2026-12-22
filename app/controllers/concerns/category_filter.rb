# frozen_string_literal: true

# The category filter of a repository listing (?category=slug, or ?category[]=slug for several).
module CategoryFilter
  private

  # The repositories filed under any of the requested categories, or all of them without a filter. Values that are
  # not text are ignored.
  def in_requested_categories(scope)
    return scope if params[:category].blank?

    scope.filed_under(Array.wrap(params[:category]).grep(String))
  end
end
