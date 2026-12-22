# frozen_string_literal: true

require "rails_helper"

# The sort and filter panels: in the left column of a wide screen, behind one button on a phone. Each filter's box
# stands on the first line of its own label, also when the French label is long.
RSpec.describe "Explore filters", type: :system do
  # The labels whose box is not level with the first line of the label.
  def strayed_boxes
    page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("fieldset .form-check")).filter((row) => {
        const box = row.querySelector("input").getBoundingClientRect()
        const line = row.querySelector("label").getClientRects()[0]
        const middle = box.top + box.height / 2
        return middle < line.top || middle > line.top + Math.min(line.height, 24)
      }).map((row) => row.textContent.trim())
    JS
  end

  def toggle
    find("#explore-filters-toggle")
  end

  # Opens the panels with the button and waits until they have finished unfolding.
  def open_filters
    wait_for_app_js
    toggle.click
    expect(page).to have_css("#explore-filters.collapse.show")
  end

  def focused
    page.evaluate_script("document.activeElement.id || document.activeElement.value")
  end

  [1280, 390].each do |width|
    it "are level with their labels at #{width} pixels" do
      resize_to_width(width)

      visit explore_path(locale: "fr")
      open_filters if width == 390

      expect(page).to have_css("fieldset .form-check", count: 14)
      expect(strayed_boxes).to eq([])
    end
  end

  it "starts each panel's title where its boxes start" do
    visit explore_path

    expect(page).to have_css("fieldset .form-check")
    offsets = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("fieldset.card")).map((panel) => {
        const title = panel.querySelector("legend")
        const start = title.getBoundingClientRect().left + parseFloat(getComputedStyle(title).paddingLeft)
        return Math.round(panel.querySelector(".form-check input").getBoundingClientRect().left - start)
      })
    JS
    expect(offsets).to eq([0, 0])
  end

  it "sends the chosen sort and filters with the search text when Search is pressed" do
    visit explore_path
    fill_in "q", with: "lamp"
    choose "sort_most_likes"
    check "category_wearable"
    check "category_internet-of-things"

    click_button "Search"

    expect(page).to have_current_path(search_path, ignore_query: true)
    expect(Rack::Utils.parse_nested_query(URI(current_url).query))
      .to eq("q" => "lamp", "sort" => "most_likes", "category" => %w[internet-of-things wearable])
    expect(page).to have_checked_field("sort_most_likes")
    expect(page).to have_checked_field("category_wearable")
  end

  it "shows the best matches first, with Relevance ticked, for a text typed on the explore page" do
    create(:repository, title: "Lamp", created_at: 2.days.ago)
    create(:repository, title: "Tall Lamp Stand Kit", created_at: 1.day.ago)

    visit explore_path
    expect(page).to have_checked_field("sort_newest")
    fill_in "q", with: "Lamp"
    click_button "Search"

    expect(page).to have_checked_field("sort_relevance")
    expect(all(".media-card-title").map(&:text)).to eq(["Lamp", "Tall Lamp Stand Kit"])

    choose "sort_newest"
    click_button "Search"

    # "Newest" was ticked before the click too: only the results page has it in the address.
    expect(page).to have_current_path(/[?&]sort=newest/)
    expect(page).to have_checked_field("sort_newest")
    expect(all(".media-card-title").map(&:text)).to eq(["Tall Lamp Stand Kit", "Lamp"])
  end

  it "stands open in the left column of a wide screen, with no button" do
    create(:repository, title: "Laser Lamp")
    resize_to_width(1280)

    visit explore_path

    expect(page).to have_css("aside fieldset", count: 2)
    expect(page).to have_no_css("#explore-filters-toggle")
    column = find("aside").native.rect
    projects = find("aside + section").native.rect
    expect(column.x + column.width).to be <= projects.x + 1
  end

  describe "on a phone" do
    let!(:wearable) { create(:repository, title: "Wearable Lamp", categories: [build(:category, name: "Wearable")]) }
    let!(:plain) { create(:repository, title: "Plain Lamp") }

    before { resize_to_phone }

    it "starts closed, so that the first project is on the first screen" do
      visit explore_path

      expect(page).to have_button("Sort and filter")
      expect(toggle["aria-expanded"]).to eq("false")
      expect(page).to have_no_css("fieldset")
      first_card = find("aside + section .card", match: :first)
      expect(first_card.evaluate_script("this.getBoundingClientRect().top")).to be < PhoneCheck::HEIGHT
      expect(crossing_elements).to eq([])
    end

    it "opens the panels, applies a filter, and comes back closed with the count in its name" do
      visit explore_path
      open_filters
      expect(toggle["aria-expanded"]).to eq("true")
      expect(crossing_elements).to eq([])

      check "category_wearable"
      click_button "Search"

      expect(page).to have_current_path(search_path, ignore_query: true)
      expect(page).to have_css("aside + section .card", text: "Wearable Lamp")
      expect(page).to have_no_css("aside + section .card", text: "Plain Lamp")
      expect(toggle["aria-expanded"]).to eq("false")
      expect(toggle.native.accessible_name.strip).to eq("Sort and filter (1 filter on)")
      expect(page).to have_no_css("fieldset")
      open_filters
      expect(page).to have_checked_field("category_wearable")
    end

    it "starts closed on every load, also on an address where it was opened before" do
      visit search_path
      open_filters
      click_button "Search"
      # The address had no query before: only the page the search answers with has one.
      expect(page).to have_current_path(/[?&]sort=(&|\z)/)
      wait_for_app_js
      expect(page).to have_button("Sort and filter")

      expect(toggle["aria-expanded"]).to eq("false")
      expect(page).to have_no_css("fieldset")
    end

    it "keeps the longer French button and panels inside the screen" do
      visit search_path(locale: "fr", category: %w[wearable internet-of-things])
      expect(page).to have_button("Trier et filtrer (2 filtres actifs)")
      expect(crossing_elements).to eq([])

      open_filters
      expect(crossing_elements).to eq([])
    end

    it "is opened, gone through and closed with the keyboard, the focus staying on the button when it closes" do
      visit explore_path
      wait_for_app_js
      find_button("Search").send_keys(:tab)
      expect(focused).to eq("explore-filters-toggle")

      toggle.send_keys(:enter)
      expect(page).to have_css("#explore-filters.collapse.show")
      expect(focused).to eq("explore-filters-toggle")
      toggle.send_keys(:tab)
      expect(focused).to eq("sort_newest")

      toggle.send_keys(:space)
      expect(page).to have_no_css("fieldset")
      expect(toggle["aria-expanded"]).to eq("false")
      expect(focused).to eq("explore-filters-toggle")
    end

    it "shows the panels and no button without JavaScript" do
      page.driver.browser.execute_cdp("Emulation.setScriptExecutionDisabled", value: true)
      visit explore_path

      expect(page).to have_css("fieldset", count: 2)
      expect(page).to have_css("fieldset .form-check", count: 14)
      expect(page).to have_no_css("#explore-filters-toggle")
    ensure
      page.driver.browser.execute_cdp("Emulation.setScriptExecutionDisabled", value: false)
    end

    %w[light dark].each do |theme|
      it "passes the accessibility rules, contrast included, closed and open in the #{theme} theme" do
        visit explore_path
        page.driver.browser.manage.add_cookie(name: "theme", value: theme, path: "/")
        visit search_path(category: %w[wearable])
        expect(page).to have_css("html[data-bs-theme='#{theme}'] #explore-filters-toggle")

        audit_accessibility("filters closed, #{theme}")
        expect(unreadable_filter_text).to eq([])
        open_filters
        audit_accessibility("filters open, #{theme}")
        expect(unreadable_filter_text).to eq([])
      end
    end

    # The button and panel parts whose text does not stand out enough from its background.
    def unreadable_filter_text
      wait_for_page_settled
      nodes = AxeAudit.run(page, only: %w[color-contrast]).flat_map(&:nodes)
      nodes.map { |node| node.target.join(" ") }.grep(/explore-filters|category_|sort_|liked|fieldset|legend/)
    end
  end
end
