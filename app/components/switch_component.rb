# frozen_string_literal: true

# A switch (Bootstrap "form-switch") in a form of its own, which sends its state at once: 1 when ticked, and the 0 of
# the hidden field Rails writes beside it when not. It has no id, because one record can be in two tables of a page,
# and autocomplete is off so that Firefox shows the stored state after a reload, not the box as it was left.
#
# url:     where the form is sent, as a PATCH. Required.
# name:    the name the state is sent under. Required.
# checked: whether the stored state is on. Required.
# label:   what a screen reader calls the switch. Required.
# kind:    :mark (a mark on a record, read as "ticked" or not) or :setting (read as "on" or "off", and drawn so that
#          off reads as off: stylesheets/switch.scss).
# size:    :regular or :large.
# locked_by:      nil, or the id of the text that says why the switch cannot be changed. With it the state is shown
#                 and cannot be moved.
# autofocus:      true puts the focus on the switch when the page opens.
# without_script: nil, or the words of a button that sends the switch on a page whose scripts do not run.
#
# A page may also pass the attributes and layout classes of ApplicationComponent; they go on the form.
class SwitchComponent < ApplicationComponent
  # the role the box has, and the class its stylesheet knows the kind by
  KINDS = { mark: [nil, nil], setting: %w[switch switch-setting] }.freeze
  SIZES = { regular: nil, large: "fs-5" }.freeze

  def initialize(url:, name:, checked:, label:, kind: :mark, size: :regular, locked_by: nil, autofocus: false, # rubocop:disable Metrics/ParameterLists
                 without_script: nil, **attributes)
    super(**attributes)
    @url = url
    @name = name
    @checked = checked
    @label = label
    role, style = choose("kind", KINDS, kind)
    @box = { role:, disabled: locked_by.present?, autofocus:, aria: { label:, describedby: locked_by } }
    @classes = ["form-check form-switch m-0", style, choose("size", SIZES, size)].compact.join(" ")
    @without_script = without_script
  end

  private

  attr_reader :url, :name, :checked, :label, :box, :classes, :without_script
end
