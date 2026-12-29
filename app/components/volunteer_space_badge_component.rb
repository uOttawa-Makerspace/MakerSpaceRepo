# frozen_string_literal: true

# The space of a volunteer task or shadowing shift: a cube in the accent colour for a space whose name holds
# "makerspace", a factory in the warning colour for any other or none. The name test is deliberately looser than
# Space#makerspace?, which matches the whole name.
#
# space:    the Space, or nil.
# small:    the smaller text size.
# fallback: what to show when there is no space; "General" when not given.
class VolunteerSpaceBadgeComponent < ViewComponent::Base
  def initialize(space:, small: true, fallback: nil)
    super()
    @space = space
    @small = small
    @fallback = fallback
  end

  private

  def makerspace? = @space&.name&.downcase&.include?("makerspace")

  def kind = makerspace? ? :accent : :warning

  def icon_class = makerspace? ? "fa-cube" : "fa-industry"

  def label = @space&.name&.capitalize || @fallback || t("volunteer_area.shared.general")
end
