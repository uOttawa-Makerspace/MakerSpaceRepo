# frozen_string_literal: true

# The header at the top of every volunteer area page: the breadcrumb, the page title with its icon, a
# line under the title and the action buttons on the right.
#
# crumbs:         [[label, path], ...], the links before the current page. The first one is drawn with
#                 the volunteer icon.
# current_crumb:  the current page's name, the last breadcrumb.
# icon:           the Font Awesome name of the title icon, such as "fa-list-check".
# title:          the page title.
# subtitle:       the line under the title, plain text.
# details slot:   markup under the title, in place of the subtitle, when a page shows more than text.
# actions_layout: :group when the buttons wrap side by side, :single for one button.
#
# The buttons are the `actions` slot, written by the page.
class VolunteerPageHeaderComponent < ViewComponent::Base
  ACTIONS_LAYOUTS = {
    group: "col-12 col-md-auto d-flex flex-wrap gap-2",
    single: "col-12 col-md-auto"
  }.freeze

  renders_one :details
  renders_one :actions

  # One keyword per part of the header.
  def initialize(crumbs:, current_crumb:, icon:, title:, subtitle: nil, actions_layout: :group) # rubocop:disable Metrics/ParameterLists
    super()

    @crumbs = crumbs
    @current_crumb = current_crumb
    @icon = icon
    @title = title
    @subtitle = subtitle
    @actions_class = ACTIONS_LAYOUTS.fetch(actions_layout)
  end

  private

  attr_reader :crumbs, :current_crumb, :icon, :title, :subtitle, :actions_class
end
