# frozen_string_literal: true

# An English field and its optional French twin (<attribute>_fr), side by side, on a form whose
# model reads them through the Translatable concern (`translates ..., bare_en: true`).
# The English field keeps its label, required flag, placeholder and validation message; the French
# one is never required. A form that already names its English field by an id of its own passes it
# as `id:`, and `marked_required: true` wraps the English label in the form's `.required` marker.
# A form whose English field has no visible label passes `aria_label:`: the English label is left
# out and the field is named by that aria-label instead.
#
#   <%= render TranslatedFieldsComponent.new(form: f, attribute: :name, label: "Name", required: true) %>
#   <%= render TranslatedFieldsComponent.new(form: f, attribute: :comments, label: "Comments", field: :trix_editor) %>
class TranslatedFieldsComponent < ViewComponent::Base
  FIELDS = %i[text_field text_area trix_editor].freeze

  # english_input_options: required, placeholder, id and aria_label of the English field.
  def initialize(form:, attribute:, label:, field: :text_field, invalid_feedback: nil, marked_required: false,
                 **english_input_options)
    raise ArgumentError, "unknown field #{field.inspect}" unless FIELDS.include?(field)

    english_input_options.assert_valid_keys(:required, :placeholder, :id, :aria_label)

    super()
    @form = form
    @attribute = attribute
    @label = label
    @field = field
    @invalid_feedback = invalid_feedback
    @marked_required = marked_required
    @english_input_options = english_input_options
  end

  private

  attr_reader :form, :field, :attribute, :label, :invalid_feedback

  def french_attribute = :"#{attribute}_fr"

  def french_label = t("admin_pages.common.in_french", label: label)

  def english_input = input_for(attribute, **@english_input_options)

  def english_label
    return if @english_input_options[:aria_label]

    english = label_for(attribute, label, id: @english_input_options[:id])
    @marked_required ? tag.div(english, class: "required") : english
  end

  def french_input = input_for(french_attribute)

  # A nil `for` or `id` is left out, so the builder's default id is used.
  def label_for(name, text, id: nil)
    form.public_send(trix? ? :trix_label : :label, name, text, { class: "form-label", for: id }.compact)
  end

  # Tag helpers leave out a false `required` and a nil `placeholder`.
  def input_for(name, required: false, placeholder: nil, id: nil, aria_label: nil)
    options = { class: "form-control", required: required, placeholder: placeholder, id: id, "aria-label": aria_label }.compact
    return tag.div(form.trix_editor(name, **options, style: "height: auto!important;"), class: "text-start") if trix?

    form.public_send(field, name, options)
  end

  def trix? = field == :trix_editor
end
