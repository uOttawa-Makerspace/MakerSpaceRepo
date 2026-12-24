# frozen_string_literal: true

# How a form-builder field shows the errors of its attribute, in Bootstrap's markup. The field gets is-invalid and
# aria-invalid and is followed by its messages in an .invalid-feedback, which the field's aria-describedby names
# after any description it already has. A label only gets is-invalid.
module FieldErrorMarkup
  OPENING_TAG = /\A<[^>]*>/

  module_function

  # html_tag is the one tag the form builder wrote (already escaped); messages are its attribute's errors.
  def wrap(view, html_tag, messages)
    html_tag = html_tag.to_str
    return mark_invalid(html_tag) if html_tag.start_with?("<label")

    field_id = html_tag[OPENING_TAG][/\sid="([^"]+)"/, 1]
    error_id = "#{field_id}_error" if field_id
    feedback = view.tag.div(one_per_line(view, messages), class: "invalid-feedback", id: error_id)
    mark_invalid(html_tag) { |opening| invalid_field(opening, error_id) } + feedback
  end

  # Under a field each problem has its own line, as messages there are often fragments; alerts use ErrorSentences.
  def one_per_line(view, messages)
    view.safe_join(messages.compact_blank.uniq.map { |message| view.sanitize(message) }, view.tag.br)
  end

  # Adds is-invalid to the tag's opening, then whatever the block adds.
  def mark_invalid(html_tag)
    html_tag.sub(OPENING_TAG) do |opening|
      opening = with_class(opening)
      block_given? ? yield(opening) : opening
    end.html_safe # rubocop:disable Rails/OutputSafety -- the builder's escaped tag with fixed attributes added
  end

  # A field is always aria-invalid; its messages are linked only when they have an id to link to.
  def invalid_field(opening, error_id)
    opening = add_attribute(opening, 'aria-invalid="true"')
    error_id ? described_by(opening, error_id) : opening
  end

  def with_class(opening)
    return opening.sub(' class="', ' class="is-invalid ') if opening.include?(' class="')

    add_attribute(opening, 'class="is-invalid"')
  end

  def described_by(opening, error_id)
    existing = opening[/ aria-describedby="([^"]*)"/, 1]
    return add_attribute(opening, %(aria-describedby="#{error_id}")) if existing.nil?

    opening.sub(%( aria-describedby="#{existing}"), %( aria-describedby="#{existing} #{error_id}"))
  end

  def add_attribute(opening, attribute)
    opening.sub(%r{(\s*/?)>\z}) { " #{attribute}#{Regexp.last_match(1)}>" }
  end
end

ActionView::Base.field_error_proc = proc do |html_tag, instance|
  FieldErrorMarkup.wrap(self, html_tag, instance.error_message)
end
