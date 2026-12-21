# frozen_string_literal: true

require "rails_helper"

# Bootstrap menus, dialogs and hints of a page are disposed when Turbo leaves
# it: a page left with a menu or dialog open comes back closed and scrollable,
# and Bootstrap holds no more components than a fresh visit builds.
RSpec.describe "Bootstrap components over Turbo visits", type: :system do
  # Counts the components Bootstrap keeps in its list, by the keys it files them under.
  def count_components_script
    <<~JS
      (() => {
        const keys = ["bs.tooltip", "bs.popover", "bs.dropdown", "bs.modal", "bs.offcanvas"];
        const { set, delete: remove } = Map.prototype;
        let live = 0;
        Map.prototype.set = function (key, value) {
          if (keys.includes(key) && !this.has(key)) live += 1;
          return set.call(this, key, value);
        };
        Map.prototype.delete = function (key) {
          if (keys.includes(key) && this.has(key)) live -= 1;
          return remove.call(this, key);
        };
        Object.defineProperty(window, "bootstrapComponentCount", { get: () => live });
      })();
    JS
  end

  before do
    @count_script = page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: count_components_script)["identifier"]
  end

  after do
    page.driver.browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: @count_script)
  end

  def component_count = page.evaluate_script("window.bootstrapComponentCount")

  def open_home
    visit root_path
    wait_for_app_js
    component_count
  end

  def open_login = find("#navbarSupportedContent [data-bs-target='#loginModal']").click

  it "comes back with the menu closed and no more components than before" do
    fresh = open_home
    click_on I18n.t("navbar.get_involved")
    expect(page).to have_css(".dropdown-menu.show")
    expect(component_count).to eq(fresh + 1)

    leave_and_restore(root_path)

    expect(page).to have_no_css(".dropdown-menu.show", visible: :all)
    expect(page).to have_no_css('[data-bs-toggle="dropdown"][aria-expanded="true"]', visible: :all)
    expect(component_count).to eq(fresh)
  end

  it "comes back with the dialog closed, no backdrop and the page scrolling" do
    fresh = open_home
    open_login
    expect(page).to have_css("#loginModal.show")
    expect(page).to have_css("body.modal-open .modal-backdrop", visible: :all)
    expect(component_count).to eq(fresh + 1)

    leave_and_restore(root_path)

    expect(page).to have_no_css(".modal-backdrop", visible: :all)
    expect(page).to have_no_css("#loginModal.show", visible: :all)
    expect(page).to have_no_css("body.modal-open", visible: :all)
    expect(page.evaluate_script("[document.body.style.overflow, document.body.style.paddingRight]")).to eq(["", ""])
    expect(component_count).to eq(fresh)
  end

  it "keeps the count of components the same over repeated visits" do
    fresh = open_home
    2.times do
      open_login
      expect(page).to have_css("#loginModal.show")
      leave_and_restore(root_path)
      expect(page).to have_no_css(".modal-backdrop", visible: :all)
    end
    expect(component_count).to eq(fresh)
  end
end
