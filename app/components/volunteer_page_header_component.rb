# frozen_string_literal: true

# The header at the top of every volunteer area page: the breadcrumb, the page title with its icon, a
# line under the title and the action buttons on the right.
#
# crumbs:         [[label, path], ...], the links before the current page. The first one is drawn with
#                 the volunteer icon.
# current:        the current page's name, the last breadcrumb.
# icon:           the Font Awesome name of the title icon, such as "fa-list-check".
# title:          the page title.
# subtitle slot:  the line under the title; the `meta` slot replaces it when the page shows more than text.
# actions_layout: :group when the buttons wrap side by side, :single for one button.
#
# The buttons are the `actions` slot, written by the page.
class VolunteerPageHeaderComponent < ViewComponent::Base
  ACTIONS_LAYOUTS = {
    group: "col-12 col-md-auto d-flex flex-wrap gap-2",
    single: "col-12 col-md-auto"
  }.freeze

  ICON = /\Afa-[a-z0-9-]+\z/

  renders_one :subtitle
  renders_one :meta
  renders_one :actions

  def initialize(crumbs:, current:, icon:, title:, actions_layout: :group)
    super()
    raise ArgumentError, "unknown icon #{icon.inspect}" unless ICON.match?(icon)

    @crumbs = crumbs
    @current = current
    @icon = icon
    @title = title
    @actions_class = ACTIONS_LAYOUTS.fetch(actions_layout)
  end

  private

  attr_reader :crumbs, :current, :icon, :title, :actions_class
end
