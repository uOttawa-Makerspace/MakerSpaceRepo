# frozen_string_literal: true

require "rails_helper"

# What only a browser can show about a project's card and a list page's menu.
RSpec.describe "Project cards", type: :system do
  let(:owner) { create(:user, :regular_user, username: "cardowner") }
  let!(:repository) do
    create(:repository, owner: owner, users: [owner], title: "Desk Lamp").tap do |repo|
      Category.create!(repository: repo, name: "Wearable")
    end
  end

  # Clicks whatever is on top at the middle of the element, as a pointer does.
  def click_on_screen(element)
    page.execute_script("arguments[0].scrollIntoView({ block: 'center', behavior: 'instant' })", element)
    page.driver.browser.action.move_to(element.native).click.perform
  end

  before do
    visit category_path(slug: "wearable", locale: "en")
    wait_for_page_settled
  end

  it "opens the project from a click on the card's picture" do
    click_on_screen(find(".media-card-picture"))

    expect(page).to have_current_path("/cardowner/#{repository.slug}")
  end

  it "opens the author's profile from a click on the author in the card's footer" do
    click_on_screen(find(".media-card-footer a", text: "cardowner"))

    expect(page).to have_current_path("/cardowner")
  end

  it "keeps the date's hint under the pointer" do
    date = find(".media-card-footer [title]")
    page.execute_script("arguments[0].scrollIntoView({ block: 'center', behavior: 'instant' })", date)

    on_top = page.evaluate_script(<<~JS, date)
      (function (element) {
        var box = element.getBoundingClientRect();
        return document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2) === element;
      })(arguments[0])
    JS
    expect(on_top).to be(true)
  end

  it "draws the focus ring round the whole card when its link is reached by keyboard" do
    link = find(".media-card-title a")
    find("#sort-dropdown-menu").send_keys(:tab)
    expect(page.evaluate_script("document.activeElement === arguments[0]", link)).to be(true)

    ring = page.evaluate_script("getComputedStyle(arguments[0], '::after').outlineStyle", link)
    covered = page.evaluate_script(<<~JS, link)
      (function (link) {
        var card = link.closest(".media-card").getBoundingClientRect();
        var picture = link.closest(".media-card").querySelector(".media-card-picture").getBoundingClientRect();
        return document.elementFromPoint(picture.x + 5, picture.y + 5) === link && card.height > picture.height;
      })(arguments[0])
    JS
    expect([ring, covered]).to eq(["solid", true])
  end

  it "opens the sort menu with the sort applied marked, and follows another" do
    click_button "Newest"
    expect(page).to have_css(".dropdown-menu.show a.active[aria-current='true']", text: "Newest", count: 1)

    within(".dropdown-menu.show") { click_link "Most Likes" }

    expect(page).to have_current_path("/category/wearable?sort=most_likes")
    expect(page).to have_button("Most Likes")
  end

  it "keeps the liked page's two menus on one row and on the screen of a phone, with long French names" do
    log_in_as(create(:user, :regular_user, username: "liker"))
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
                                    width: PhoneCheck::WIDTH, height: PhoneCheck::HEIGHT,
                                    deviceScaleFactor: 1, mobile: true)
    visit likes_user_path("liker", category: "wearable", sort: "most_makes", locale: "fr")
    wait_for_page_settled
    expect(page).to have_button("Plus de fabrications")

    tops = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("#repositories-index .dropdown > button"), b => b.getBoundingClientRect().top)
    JS
    expect(tops.size).to eq(2)
    expect(tops.uniq.size).to eq(1)
    expect(page.evaluate_script(PhoneCheck::CROSSING_ELEMENTS)).to eq([])
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end
