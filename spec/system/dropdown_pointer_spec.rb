# frozen_string_literal: true

require "rails_helper"

# From 1200px the header navbar's dropdown menus hang from the bar with a pointer drawn above
# them. A dropdown on the page itself opens just under its button and has no pointer, which
# would cover the button's label.
RSpec.describe "Dropdown menu pointers", type: :system do
  let(:space) { create(:space) }
  let(:staff) { create(:user, :staff, space: space) }

  def pointer_style(menu)
    page.evaluate_script(<<~JS, menu)
      (() => {
        const pointer = getComputedStyle(arguments[0], "::before");
        return { content: pointer.content, display: pointer.display };
      })()
    JS
  end

  # The highest point of the open menu, counting a pointer drawn above it, and the bottom of its button.
  def menu_top_and_button_bottom(button, menu)
    page.evaluate_script(<<~JS, button, menu)
      (() => {
        const [button, menu] = [arguments[0], arguments[1]];
        const pointer = getComputedStyle(menu, "::before");
        const menuTop = menu.getBoundingClientRect().top;
        const drawn = pointer.content !== "none" && pointer.display !== "none";
        return [drawn ? menuTop + parseFloat(pointer.top) : menuTop, button.getBoundingClientRect().bottom];
      })()
    JS
  end

  it "keeps the pointer on the main and staff header navbars' dropdown menus" do
    log_in_as(staff, to: staff_dashboard_index_path(locale: "en"))
    toggle = find("nav.navbar .nav-item.dropdown > [data-bs-toggle='dropdown']", match: :first)
    toggle.click
    menu = find("nav.navbar .dropdown-menu.show")

    expect(pointer_style(menu)).to eq("content" => '""', "display" => "block")

    find("nav.navbar-staff .nav-item.dropdown [data-bs-toggle='dropdown']", match: :first).click
    staff_menu = find("nav.navbar-staff .dropdown-menu.show")
    expect(pointer_style(staff_menu)).to eq("content" => '""', "display" => "block")
  end

  it "opens the staff dashboard's download menu below its button without a pointer" do
    log_in_as(staff, to: staff_dashboard_index_path(locale: "en"))
    button = find("button.dropdown-toggle", text: "Download...")
    button.click
    menu = button.find(:xpath, "following-sibling::*[contains(@class, 'dropdown-menu')][contains(@class, 'show')]" \
                               "[starts-with(@data-popper-placement, 'bottom')]")

    expect(pointer_style(menu)["content"]).to eq("none")
    menu_top, button_bottom = menu_top_and_button_bottom(button, menu)
    expect(menu_top).to be >= button_bottom
  end
end
