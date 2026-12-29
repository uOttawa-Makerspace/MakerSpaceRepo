# frozen_string_literal: true

require "rails_helper"

# "New features" of the admin area in a browser: a person's switch, the question before a look is turned off for
# everyone, and the page on a phone and without scripts.
RSpec.describe "The New features page", type: :system do
  let!(:admin) { create(:user, :admin, name: "Ada Admin") }
  let!(:bruno) { create(:user, :admin, name: "Bruno Brownlee") }
  let(:look) { NewLook.new(:calendar) }

  def open_page(**params) = log_in_as(admin, to: admin_new_features_path(**params))

  def row(user) = find("tr[data-person='#{user.id}']")

  def switch_of(user) = row(user).find("input[role='switch']")

  def box(user, state = "") = "input[aria-label='New calendar for #{user.name}']#{state}"

  def press_key(*keys) = page.driver.browser.action.send_keys(*keys).perform

  it "switches a person with the keyboard" do
    open_page

    switch_of(bruno).send_keys(:space)

    # the page opened again with the focus where it was left, so the next press needs no tabbing
    expect(row(bruno)).to have_css(box(bruno, ":checked:focus"))
    expect(row(bruno)).to have_text("New")
    expect(look.on_for?(bruno)).to be(true)

    press_key(:space)

    expect(row(bruno)).to have_css(box(bruno, ":not(:checked):focus"))
    expect(row(bruno)).to have_text("Tried the new one and went back")
  end

  it "keeps the focus on a person's switch while the question is open" do
    look.choose(admin, true)
    open_page(ask: "calendar")
    expect(page).to have_css("a:focus", text: "Keep it")

    switch_of(bruno).send_keys(:space)

    expect(row(bruno)).to have_css(box(bruno, ":checked:focus"))
    expect(page).to have_text("Turn the new calendar off for everyone?")
  end

  it "asks before it turns the look off, with the safe answer focused, and keeps the choices" do
    look.choose(bruno, true)
    open_page

    click_button "Off for everyone"

    expect(page).to have_text("1 person goes back to the old calendar the next time they open it.")
    expect(page.evaluate_script("document.activeElement.textContent.trim()")).to eq("Keep it")
    press_key(:enter)
    expect(page).to have_no_text("Turn the new calendar off for everyone?")
    expect(look.everyone).to eq("choose")

    click_button "Off for everyone"
    click_button "Turn it off"

    expect(page).to have_css("button[value='off'][aria-pressed='true']:focus")
    expect(row(bruno)).to have_css(box(bruno, ":disabled:not(:checked)"))
    click_button "People choose"
    expect(row(bruno)).to have_css(box(bruno, ":checked"))
    expect(page).to have_css("button[value='choose'][aria-pressed='true']:focus")
  end

  it "searches on Enter and filters by who uses the new one" do
    look.choose(bruno, true)
    open_page

    fill_in "Find a person…", with: "ada\n"
    expect(page).to have_css("tr[data-person]", count: 1)
    expect(row(admin)).to have_text("Ada Admin")

    click_link "Uses the new one 0"
    expect(page).to have_text("Nobody matches.")
  end

  it "has a Save button beside each switch when scripts do not run" do
    open_page

    without_scripts do
      visit admin_new_features_path
      switch_of(bruno).click
      row(bruno).find("button[aria-label='Save: New calendar for Bruno Brownlee']").click

      expect(row(bruno)).to have_text("New")
      expect(look.on_for?(bruno)).to be(true)
    end
  end

  # how a switch is drawn: the box's appearance and the picture of its knob
  def drawn(user)
    switch_of(user).evaluate_script("[getComputedStyle(this).appearance, getComputedStyle(this).backgroundImage]")
  end

  # The colour a button is painted in, read beside its words. getComputedStyle gives the page's own colour, which
  # forced colours paint over, so the pixels are read.
  def painted(selector)
    png = find(selector).native.screenshot_as(:png)
    image = Vips::Image.new_from_buffer(png, "")
    image.getpoint(6, image.height / 2).first(3)
  end

  %w[light dark].each do |theme|
    it "tells the state in force and the filter on from the others with forced colours in the #{theme} theme" do
      open_page
      reload_in_theme(theme)
      page.driver.browser.execute_cdp("Emulation.setEmulatedMedia",
                                      features: [{ name: "forced-colors", value: "active" }])

      expect(painted("button[value='choose']")).not_to eq(painted("button[value='on']"))
      filter = "[aria-label='Which people are listed'] a"
      expect(painted("#{filter}[aria-current='true']")).not_to eq(painted("#{filter}:not([aria-current])"))
    ensure
      page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [])
    end

    it "tells on from off with forced colours in the #{theme} theme" do
      look.choose(bruno, true)
      open_page
      reload_in_theme(theme)
      expect(drawn(admin).first).to eq("none")

      page.driver.browser.execute_cdp("Emulation.setEmulatedMedia",
                                      features: [{ name: "forced-colors", value: "active" }])

      expect([drawn(admin), drawn(bruno)]).to eq([["auto", "none"]] * 2)
    ensure
      page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [])
    end
  end

  it "fits a phone, with a line under each name" do
    look.choose(bruno, true)
    page.current_window.resize_to(390, 844)
    open_page

    expect(row(bruno)).to have_text("New calendar")
    expect(row(admin)).to have_text("Old calendar")
    expect(page).to have_css("button[value='on']", text: "On for all", exact_text: true)
    expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= 390
    switch_of(admin).click
    expect(row(admin)).to have_text("New calendar")
  end

  %w[light dark].each do |theme|
    it "passes the accessibility rules, contrast included, in the #{theme} theme" do
      look.choose(bruno, true)
      open_page(ask: "calendar")
      reload_in_theme(theme)
      wait_for_page_settled

      expect(page).to be_axe_clean.within("main").according_to(*AxeAudit::TAGS)

      click_button "Turn it off"
      expect(page).to have_css(box(bruno, ":disabled"))
      wait_for_page_settled
      expect(page).to be_axe_clean.within("main").according_to(*AxeAudit::TAGS)
    end
  end
end
