# frozen_string_literal: true

# Assigning has_many_attached replaces the whole set, so a form that posts only its new uploads would
# drop the files already stored. keeping_stored adds the stored files of one attachment back into the
# submitted attributes, so the form's uploads are added to them. Files are removed only through the
# form's own remove controls, never by saving the form.
module KeepsStoredAttachments
  extend ActiveSupport::Concern

  # `attributes` with the stored files of attachment `name` listed before the submitted uploads (blank
  # entries, such as the empty value a multiple file field always posts, are ignored). Attributes
  # that do not mention `name` are returned as they are: assigning them leaves the files alone.
  def keeping_stored(attributes, name)
    return attributes unless attributes.key?(name)

    attributes.merge(name => public_send(name).map(&:signed_id) + Array(attributes[name]).compact_blank)
  end
end
