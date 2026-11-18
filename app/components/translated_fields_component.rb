# frozen_string_literal: true

# An English field and its optional French twin (<attribute>_fr), side by side, on a form whose
# model reads them through the Translatable concern (`translates ..., bare_en: true`).
# The English field keeps its label, required flag, placeholder and validation message; the French
# one is never required.
#
#   <%= render TranslatedFieldsComponent.new(form: f, attribute: :name, label: "Name", required: true) %>
#   <%= render TranslatedFieldsComponent.new(form: f, attribute: :comments, label: "Comments", field: :trix_editor) %>
class TranslatedFieldsComponent < ViewComponent::Base
  FIELDS = %i[text_field text_area trix_editor].freeze

  def initialize(form:, attribute:, label:, field: :text_field, required: false, placeholder: nil,
                 invalid_feedback: nil)
    raise ArgumentError, "unknown field #{field.inspect}" unless FIELDS.include?(field)

    super()
    @form = form
    @attribute = attribute
    @label = label
    @field = field
    @required = required
    @placeholder = placeholder
    @invalid_feedback = invalid_feedback
  end

  private

  attr_reader :form, :field, :attribute, :label, :invalid_feedback

  def french_attribute = :"#{attribute}_fr"

  def french_label = t("admin_pages.common.in_french", label: label)

  def english_input = input_for(attribute, required: @required, placeholder: @placeholder)

  def french_input = input_for(french_attribute)

  def label_for(name, text)
    form.public_send(trix? ? :trix_label : :label, name, text, class: "form-label")
  end

  # Tag helpers leave out a false `required` and a nil `placeholder`.
  def input_for(name, required: false, placeholder: nil)
    options = { class: "form-control", required: required, placeholder: placeholder }
    return tag.div(form.trix_editor(name, **options, style: "height: auto!important;"), class: "text-start") if trix?

    form.public_send(field, name, options)
  end

  def trix? = field == :trix_editor
end
