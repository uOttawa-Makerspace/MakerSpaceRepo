# frozen_string_literal: true

# The list of problems at the top of a form the server sent back: a heading and one line per error
# message of the record. Renders nothing when the record has no errors.
#
# record:    the model whose errors are listed.
# heading:   the translated heading, which says how many errors there are.
# contained: draws the box inside a Bootstrap container, for pages that are not already in one.
class FormErrorsComponent < ViewComponent::Base
  def initialize(record:, heading:, contained: false)
    super()
    @record = record
    @heading = heading
    @contained = contained
  end

  def render?
    record.errors.any?
  end

  private

  attr_reader :record, :heading

  def css_class
    "container" if @contained
  end
end
