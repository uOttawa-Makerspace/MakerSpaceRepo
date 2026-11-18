# frozen_string_literal: true

# An English field and its optional French twin (<attribute>_fr), side by side, on an admin form
# whose model reads them through the Translatable concern (`translates ..., bare_en: true`).
# The English field keeps its label and its required flag; the French one is never required.
#
#   <%= render TranslatedFieldsComponent.new(form: f, attribute: :name, label: "Name", required: true) %>
#   <%= render TranslatedFieldsComponent.new(form: f, attribute: :comments, label: "Comments", field: :trix_editor) %>
class TranslatedFieldsComponent < ViewComponent::Base
  FIELDS = %i[text_field text_area trix_editor].freeze

  def initialize(form:, attribute:, label:, field: :text_field, required: false)
    raise ArgumentError, "unknown field #{field.inspect}" unless FIELDS.include?(field)

    super()
    @form = form
    @attribute = attribute
    @label = label
    @field = field
    @required = required
  end

  private

  attr_reader :form, :field

  # [attribute, label, required] for the English column, then the French one.
  def columns
    [[@attribute, @label, @required],
     [:"#{@attribute}_fr", t("admin_pages.common.in_french", label: @label), false]]
  end

  def label_for(attribute, text)
    form.public_send(trix? ? :trix_label : :label, attribute, text, class: "form-label")
  end

  def input_for(attribute, required)
    options = { class: "form-control", required: required || nil }
    options[:style] = "height: auto!important;" if trix?
    form.public_send(field, attribute, options)
  end

  def trix? = field == :trix_editor
end
