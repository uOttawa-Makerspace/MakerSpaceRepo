# frozen_string_literal: true

require "rails_helper"

# The orange buttons in every state, both themes: the fill and the text colour the
# browser draws when the button is at rest, keyboard-focused, hovered, pressed and
# disabled. Read as computed colours of sample buttons on the login page.
RSpec.describe "Primary button states", type: :system, skip_bullet: true do
  def sample
    <<~HTML
      <div id="button-sample">
        <button type="button" id="primary" class="btn btn-primary">Save</button>
        <button type="button" id="outline" class="btn btn-outline-primary">Edit</button>
        <button type="button" id="ceed" class="btn btn-ceed">Join</button>
        <button type="button" id="outline-ceed" class="btn btn-outline-ceed">View</button>
        <button type="button" id="disabled" class="btn btn-primary" disabled>Save</button>
      </div>
    HTML
  end

  white = "rgb(255, 255, 255)"
  light_rest = ["rgb(226, 72, 41)", white]
  dark_rest = ["rgb(217, 61, 29)", white]
  black = "rgb(0, 0, 0)"
  light_hover = ["rgb(230, 99, 73)", black]
  light_active = ["rgb(232, 109, 84)", black]
  light_outline = ["rgb(226, 72, 41)", black]
  dark_hover = ["rgb(184, 52, 25)", black]
  dark_active = ["rgb(174, 49, 23)", black]
  dark_outline = ["rgb(217, 61, 29)", black]

  # [fill, text] per theme, button and state, as drawn today.
  let(:expected) do
    {
      "light" => {
        "primary" => { rest: light_rest, focus: light_hover, hover: light_hover, active: light_active },
        "outline" => { focus: light_outline, hover: light_outline, active: light_outline },
        "ceed" => { rest: light_rest, hover: ["rgb(215, 68, 39)", white] },
        "outline-ceed" => { hover: ["rgb(226, 72, 41)", white] }
      },
      "dark" => {
        "primary" => { rest: dark_rest, focus: dark_hover, hover: dark_hover, active: dark_active },
        "outline" => { focus: dark_outline, hover: dark_outline, active: dark_outline }
      }
    }
  end

  def colours_of(id)
    page.evaluate_script(<<~JS)
      (() => { const s = getComputedStyle(document.getElementById(#{id.to_json})); return [s.backgroundColor, s.color]; })()
    JS
  end

  # Waits for the button's colour transition to end on the expected colours.
  def expect_colours(id, colours)
    page.document.synchronize do
      actual = colours_of(id)
      next if actual == colours

      raise Capybara::ExpectationNotMet, "#{id}: #{actual.inspect}, expected #{colours.inspect}"
    end
  end

  def use_theme(theme)
    visit "/robots.txt"
    page.driver.browser.manage.add_cookie(name: "theme", value: theme, path: "/")
  end

  def show_sample(theme)
    use_theme(theme)
    visit login_path
    expect(page).to have_css("html[data-bs-theme='#{theme}']")
    page.execute_script("document.body.insertAdjacentHTML('beforeend', arguments[0])", sample)
    expect(page).to have_css("#button-sample")
  end

  # Puts each sample button that has colours for the state into it, then checks them;
  # the block, if any, leaves the state.
  def check_state(theme, state, enter)
    expected.fetch(theme).each do |id, states|
      next unless states.key?(state)

      enter.call(id)
      expect_colours(id, states.fetch(state))
      yield if block_given?
    end
  end

  %w[light dark].each do |theme|
    it "draws the orange buttons focused, hovered and pressed, #{theme} theme" do
      show_sample(theme)
      check_state(theme, :rest, ->(_id) {})
      # Focused from script before any pointer input, so the keyboard focus style applies.
      check_state(theme, :focus, lambda { |id|
        page.execute_script("document.getElementById(arguments[0]).focus()", id)
        expect(page.evaluate_script("document.activeElement.matches(':focus-visible')")).to be true
      })
      page.execute_script("document.activeElement.blur()")
      check_state(theme, :hover, ->(id) { find_by_id(id).hover })
      press = ->(id) { page.driver.browser.action.move_to(find_by_id(id).native).click_and_hold.perform }
      check_state(theme, :active, press) { page.driver.browser.action.release.perform }
    end

    it "draws a disabled primary button with black text, #{theme} theme" do
      show_sample(theme)
      expect(colours_of("disabled").last).to eq(black)
    end
  end
end
