class Category < ApplicationRecord
  include ProjectLabel

  # The slugs of the categories offered as filters.
  FILTERS = %w[
    internet-of-things
    course-related-projects
    gng2101/gng2501
    gng1103/gng1503
    health-sciences
    wearable
    mobile-development
    virtual-reality
    other-projects
    uottawa-team-projects
  ].freeze

  belongs_to :repository, -> { including_hidden }, optional: true
  belongs_to :category_option, optional: true
  belongs_to :project_proposal, optional: true

  # Also the categories linked to an option with one of the slugs, whatever their own name.
  def self.with_slug(slugs)
    super.or(where(category_option_id: CategoryOption.with_slug(slugs).select(:id)))
  end
end
