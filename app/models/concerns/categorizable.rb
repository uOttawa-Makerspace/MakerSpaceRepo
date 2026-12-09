# frozen_string_literal: true

# A record people tag with up to five categories, by name (repositories and project proposals).
module Categorizable
  extend ActiveSupport::Concern

  CATEGORY_LIMIT = 5

  included do
    has_many :categories, dependent: :destroy
  end

  # Saves the edit, then replaces the categories, in one transaction. Names of nil (the request did not send
  # the field) keep the stored categories; an empty list clears them. A refused edit changes nothing. A context
  # (for example :form) adds the validations declared for it to the usual create or update ones.
  def update_with_categories(attributes, category_names, context: nil)
    transaction do
      next false unless save_edit(attributes, context)

      replace_categories(category_names) unless category_names.nil?
      true
    end
  end

  # Blank names are skipped and only the first five are kept.
  def replace_categories(category_names)
    categories.destroy_all
    Array(category_names).compact_blank.first(CATEGORY_LIMIT).each { |name| categories.create!(name: name) }
  end

  private

  def save_edit(attributes, context)
    return update(attributes) if context.nil?

    assign_attributes(attributes)
    save(context: [default_validation_context, context])
  end
end
