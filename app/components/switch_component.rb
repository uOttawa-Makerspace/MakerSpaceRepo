# frozen_string_literal: true

# A switch (Bootstrap "form-switch") in a form of its own, which sends its state at once: 1 when ticked, and the 0 of
# the hidden field Rails writes beside it when not. It has no id, because one record can be in two tables of a page,
# and autocomplete is off so that Firefox shows the stored state after a reload, not the box as it was left.
#
# url:     where the form is sent, as a PATCH. Required.
# name:    the name the state is sent under. Required.
# checked: whether the stored state is on. Required.
# label:   what a screen reader calls the switch. Required.
#
# A page may also pass the attributes and layout classes of ApplicationComponent; they go on the form.
class SwitchComponent < ApplicationComponent
  def initialize(url:, name:, checked:, label:, **attributes)
    super(**attributes)
    @url = url
    @name = name
    @checked = checked
    @label = label
  end

  private

  attr_reader :url, :name, :checked, :label
end
