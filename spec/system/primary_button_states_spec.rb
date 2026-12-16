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
  light_hover = ["rgb(192, 61, 35)", white]
  light_active = ["rgb(181, 58, 33)", white]
  dark_hover = ["rgb(184, 52, 25)", white]
  dark_active = ["rgb(174, 49, 23)", white]

  # [fill, text] per theme, button and state. Hovered, focused and pressed fills are
  # darker than the resting fill, and the text stays white.
  let(:expected) do
    {
      "light" => {
        "primary" => { rest: light_rest, focus: light_hover, hover: light_hover, active: light_active },
        "outline" => { focus: light_hover, hover: light_hover, active: light_active },
        "ceed" => { rest: light_rest, hover: light_hover },
        "outline-ceed" => { hover: light_hover }
      },
      "dark" => {
        "primary" => { rest: dark_rest, focus: dark_hover, hover: dark_hover, active: dark_active },
        "outline" => { focus: dark_hover, hover: dark_hover, active: dark_active }
      }
    }
  end

  def rgb_of(css) = css.scan(/\d+/).first(3).map { |c| c.to_i / 255.0 }

  def luminance(css)
    r, g, b = rgb_of(css).map { |c| c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4 }
    (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
  end

  def contrast(one, other)
    light, dark = [luminance(one), luminance(other)].sort.reverse
    (light + 0.05) / (dark + 0.05)
  end

  def colours_of(id)
    page.evaluate_script(<<~JS)
      (() => { const s = getComputedStyle(document.getElementById(#{id.to_json})); return [s.backgroundColor, s.color]; })()
    JS
  end

  # Waits for the button's colour transition to end on the expected colours. A
  # resting light-theme button has white text on the brand orange, 4.04:1: its text
  # is bold and large (accessibility.scss), for which 3:1 is enough.
  def expect_colours(id, colours, minimum)
    page.document.synchronize do
      actual = colours_of(id)
      next if actual == colours

      raise Capybara::ExpectationNotMet, "#{id}: #{actual.inspect}, expected #{colours.inspect}"
    end
    expect(contrast(*colours)).to be >= minimum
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
      expect_colours(id, states.fetch(state), state == :rest ? 3 : 4.5)
      yield if block_given?
    end
  end

  %w[light dark].each do |theme|
    it "keeps white text at 4.5:1 or more on a darker fill when focused, hovered or pressed, #{theme} theme" do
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

    it "keeps the white text on a disabled primary button, #{theme} theme" do
      show_sample(theme)
      expect(colours_of("disabled").last).to eq(white)
    end
  end
end
