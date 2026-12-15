# frozen_string_literal: true

# Helpers for the help pages and the getting started and licence layouts.
module HelpHelper
  # A link in the side list of the getting started and licence layouts,
  # marked as the current page when it is the page shown.
  def help_side_link(label, path)
    link_to label, path, aria: {current: ("page" if current_page?(path))}
  end
end
