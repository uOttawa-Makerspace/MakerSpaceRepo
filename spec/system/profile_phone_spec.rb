# frozen_string_literal: true

require "rails_helper"

# A profile on a phone and on a wide screen.
RSpec.describe "Profile layout on screen", type: :system do
  let(:owner) { create(:user, :regular_user) }

  def box(selector)
    page.evaluate_script("document.querySelector(#{selector.to_json}).getBoundingClientRect().toJSON()")
  end

  def open_profile(width)
    resize_to_width(width)
    log_in_as(owner)
    visit user_path(owner.username)
    expect(page).to have_css("#myTab")
    wait_for_page_settled
  end

  # The distinct widths and lines of the elements found.
  def widths_and_lines(selector)
    page.evaluate_script(<<~JS)
      (() => {
        const boxes = Array.from(document.querySelectorAll(#{selector.to_json})).map((e) => e.getBoundingClientRect())
        return [new Set(boxes.map((b) => Math.round(b.width))).size, new Set(boxes.map((b) => Math.round(b.top))).size]
      })()
    JS
  end

  it "shows the name above the picture on a phone" do
    open_profile(390)

    expect(box("h1")["bottom"]).to be < box("img.profile-img")["top"]
    expect(box(".profile-work")["bottom"]).to be <= box("#myTab")["top"]
  end

  it "leaves room under the name and membership and under the details on a phone" do
    open_profile(390)

    expect(box("img.profile-img")["top"] - box(".profile-head")["bottom"]).to be >= 16
    expect(box("#myTab")["top"] - box(".profile-work")["bottom"]).to be >= 16
  end

  def column_borders
    page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll(".profile-column")).map((column) => getComputedStyle(column).borderLeftWidth)
    JS
  end

  it "draws the line beside the right column on a wide screen only" do
    open_profile(1280)
    expect(column_borders).to eq(%w[1px 1px])

    resize_to_phone
    expect(column_borders).to eq(%w[0px 0px])
  end

  def bottom_of(selector)
    page.evaluate_script(<<~JS)
      Math.max(...Array.from(document.querySelectorAll(#{selector.to_json})).map((e) => e.getBoundingClientRect().bottom))
    JS
  end

  it "draws the line down to the end of the details when they are the longer side" do
    12.times { create(:certification, user: owner) }
    open_profile(1280)

    expect(bottom_of(".profile-work")).to be > bottom_of("#user-show-links")
    expect(bottom_of(".profile-column")).to be >= bottom_of(".profile-work")
  end

  it "keeps the picture left of the name and the tabs on a wide screen" do
    open_profile(1280)

    picture = box("img.profile-img")
    expect(box("h1")["left"]).to be > picture["right"]
    expect(box("h1")["top"]).to be < picture["bottom"]
    expect(box("#myTab")["left"]).to be > picture["right"]
    expect(box("#myTab")["top"]).to be < picture["bottom"]
    expect(box("#user-show-links")["left"]).to be > picture["right"]
  end

  it "keeps the line under the tabs as wide as the tabs on a wide screen" do
    open_profile(1280)

    expect(box("#myTab ul")["width"]).to be < box("#myTab")["width"]
  end

  # The tabs and counts whose words leave their link, or the screen.
  def words_outside
    page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("#myTab .nav-link, #user-show-links a")).filter((link) => {
        const words = document.createRange()
        words.selectNodeContents(link)
        const inside = link.getBoundingClientRect()
        return Array.from(words.getClientRects()).some((r) => r.right > Math.min(inside.right, window.innerWidth) + 0.5)
      }).map((link) => link.textContent.trim())
    JS
  end

  %w[en fr].product([320, 390]).each do |locale, width|
    it "keeps the words of the tabs and counts on the screen at #{width} pixels in #{locale}" do
      open_profile(width)
      visit user_path(owner.username, locale: locale)
      expect(page).to have_css("html[lang='#{locale}'] #myTab")
      wait_for_page_settled

      expect(words_outside).to eq([])
      expect(crossing_elements).to eq([])
    end
  end

  it "wraps the tabs into equal cells on a phone" do
    open_profile(390)

    expect(widths_and_lines("#myTab .nav-item")).to eq([1, 2])
  end

  [320, 390].each do |width|
    it "keeps the three counts on one line at #{width} pixels" do
      open_profile(width)

      expect(widths_and_lines("#user-show-links a").last).to eq(1)
    end
  end
end
