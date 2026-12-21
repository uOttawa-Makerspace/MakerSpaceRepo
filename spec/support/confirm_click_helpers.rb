# frozen_string_literal: true

# Clicks on buttons that ask for confirmation, for the browser specs.
#
# `button` is the button's text (or id), found enabled within the current scope,
# as a confirming button is only enabled once its controller connected; or an
# element already found. `text` is the prompt expected, as for accept_confirm.
# The click itself brings the button into view first (spec/support/click_in_view.rb).
module ConfirmClickHelpers
  def accept_confirm_click(button, text = nil)
    target = confirming_button(button)
    accept_confirm(text) { target.click }
  end

  def dismiss_confirm_click(button, text = nil)
    target = confirming_button(button)
    dismiss_confirm(text) { target.click }
  end

  private

  def confirming_button(button)
    button.is_a?(Capybara::Node::Element) ? button : find_button(button)
  end
end

RSpec.configure do |config|
  config.include ConfirmClickHelpers, type: :system
end
