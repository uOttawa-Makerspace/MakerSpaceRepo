# frozen_string_literal: true

# The category of a volunteer task, as a grey label in capitals: the translated name of a known category, else the
# stored text capitalised.
class VolunteerCategoryBadgeComponent < ViewComponent::Base
  def initialize(category:)
    super()
    @category = category
  end

  def call
    name = helpers.task_category_name(@category, @category.to_s.capitalize)
    render BadgeComponent.new(name, kind: :neutral, look: :muted, small: true, uppercase: true)
  end
end
