# frozen_string_literal: true

# A label on projects (a category or a piece of equipment) with a page that lists them, at an address made from its
# name: "Laser Cutter" is at laser-cutter. A name in both languages goes by its English half, so projects filed under
# "Virtual Reality" and under "Virtual Reality / Realité virtuelle" share the page virtual-reality.
module ProjectLabel
  extend ActiveSupport::Concern

  # The slug of a name; a slug is its own. Spaces become dashes, and so do dots, which would start a format in an
  # address. Null bytes, which PostgreSQL refuses and no stored name holds, are dropped.
  def self.slug(name)
    name.sub(%r{(.) / .*}m, '\\1').delete("\0").downcase.tr(" .", "-")
  end

  class_methods do
    # The labels whose name has one of these slugs. The SQL follows the rule of ProjectLabel.slug.
    def with_slug(slugs)
      where("TRANSLATE(LOWER(REGEXP_REPLACE(name, '(.) / .*', '\\1')), ' .', '--') IN (?)",
            Array(slugs).map { |slug| ProjectLabel.slug(slug) })
    end
  end

  def slug = ProjectLabel.slug(name)
end
