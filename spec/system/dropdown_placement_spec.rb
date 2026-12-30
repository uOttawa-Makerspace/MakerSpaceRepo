# frozen_string_literal: true

require "rails_helper"

# A dropdown on the page itself opens just under its button, so its label stays readable, and
# draws nothing over its own edge to point at it.
RSpec.describe "Dropdown menus on a page", type: :system do
  let(:space) { create(:space) }
  let(:staff) { create(:user, :staff, space: space) }

  def menu_edges_and_pointer(button, menu)
    page.evaluate_script(<<~JS, button, menu)
      (() => [arguments[1].getBoundingClientRect().top, arguments[0].getBoundingClientRect().bottom,
              getComputedStyle(arguments[1], "::before").content])()
    JS
  end

  it "opens the staff dashboard's download menu below its button" do
    log_in_as(staff, to: staff_dashboard_index_path(locale: "en"))
    button = find("button.dropdown-toggle", text: "Download...")
    button.click
    menu = button.find(:xpath, "following-sibling::*[contains(@class, 'dropdown-menu')][contains(@class, 'show')]" \
                               "[starts-with(@data-popper-placement, 'bottom')]")

    menu_top, button_bottom, pointer = menu_edges_and_pointer(button, menu)
    expect(menu_top).to be >= button_bottom
    expect(pointer).to eq("none")
  end
end
