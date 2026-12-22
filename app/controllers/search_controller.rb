# frozen_string_literal: true

class SearchController < SessionsController
  include RepositorySorting
  include CategoryFilter

  before_action :current_user
  before_action :no_container
  before_action :set_query
  before_action :set_liked_only, only: :search

  helper_method :sort_options, :sort_value

  SEARCH_SORT_BY_OPTIONS = %i[
    newest
    most_likes
    most_makes
    recently_updated
  ].freeze

  def explore
    scope = in_requested_categories(Repository.public_repos.with_card_data.order([sort_order].to_h))

    @pagy, @repositories = pagy(scope, limit: 12)
  end

  def search
    # With a search text and no sort chosen, the most relevant come first; a chosen sort comes first otherwise and
    # relevance only breaks its ties.
    @relevance_first = @query.present? && !sort_chosen?
    scope = in_requested_categories(liked_only(Repository.public_repos.with_card_data))
    scope = scope.order([sort_order].to_h) unless @relevance_first
    scope = scope.search(@query) if @query

    @pagy, @repositories = pagy(scope, limit: 12)

    # Shim the explore page
    render :explore
  end

  def category
    repos = Repository.public_repos.with_card_data.filed_under([params[:slug]])
    @pagy, @repositories = pagy(order_category_repos(repos), limit: 12)
  end

  def equipment
    repos = Repository.public_repos.with_card_data
                      .where(id: Equipment.with_slug(params[:slug]).select(:repository_id))
    @pagy, @repositories = pagy(repos.order([sort_order].to_h), limit: 12)
  end

  private

  # The sort applied: relevance when the search page orders by it, otherwise as on every repository listing.
  def sort_key
    @relevance_first ? "relevance" : super
  end

  # The sorts offered: relevance too while there is a search text.
  def sort_options
    @query ? [:relevance, *SEARCH_SORT_BY_OPTIONS] : SEARCH_SORT_BY_OPTIONS
  end

  # What a sort sends with the search form. While no sort was chosen "newest" is ticked without a search text, so it
  # sends no sort: a text typed beside it then brings the most relevant first.
  def sort_value(sort)
    sort == :newest && !@query && !sort_chosen? ? "" : sort
  end

  # Whether the liked filter is on. Only the search page applies it, and only for a signed-in user.
  def set_liked_only
    @liked_only = signed_in? && params[:liked].present?
  end

  # The signed-in user's liked repositories only, when the liked filter is on.
  def liked_only(scope)
    return scope unless @liked_only

    scope.includes(:likes).where(likes: { user_id: @user.id })
  end

  # The search text as a plain string without NUL bytes; nil when it is
  # missing, blank, or sent as an array or hash.
  def set_query
    @query = params[:q].delete("\u0000").presence if params[:q].is_a?(String)
  end

  # Featured repositories only, most recently updated first, when asked; otherwise every one in the sort order.
  def order_category_repos(repos)
    return repos.where(featured: true).order(updated_at: :desc) if params["featured"]

    repos.order([sort_order].to_h)
  end
end
