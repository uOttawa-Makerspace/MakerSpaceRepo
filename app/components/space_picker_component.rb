# frozen_string_literal: true

# The "current space" select of the staff pages and the question bank. Choosing a space saves it as the user's
# current space and reloads the page (space-picker Stimulus controller). The select keeps the id set_space_id.
#
# spaces: [name, id] pairs; selected: the current space id; css_class: the select's classes.
class SpacePickerComponent < ViewComponent::Base
  def initialize(spaces:, selected:, css_class:)
    super()
    @spaces = spaces
    @selected = selected
    @css_class = css_class
  end

  private

  attr_reader :spaces, :selected, :css_class
end
