# frozen_string_literal: true

require "rails_helper"

# The accessibility audit waits for the page to settle first, including any fade
# still playing: axe blends an element's opacity into its text colour, so an
# audit during a fade reports contrast the user never sees.
RSpec.describe "Page settled before an accessibility audit", type: :system do
  before { visit login_path }

  def add_to_page(html, css)
    page.execute_script(<<~JS, html, css)
      const style = document.createElement("style");
      style.textContent = arguments[1];
      document.head.append(style);
      document.body.insertAdjacentHTML("beforeend", arguments[0]);
    JS
  end

  def opacity(id) = page.evaluate_script("getComputedStyle(document.getElementById(arguments[0])).opacity", id)

  it "waits until a fade-in has finished" do
    add_to_page('<p id="fading" class="fading">Fading in</p>',
                ".fading { opacity: 0; transition: opacity 1s linear; } .fading.shown { opacity: 1; }")
    # Reading the layout first makes the browser start from opacity 0, so the class change fades.
    page.execute_script("const p = document.getElementById('fading'); p.offsetWidth; p.classList.add('shown')")
    expect(page).to have_css("#fading", text: "Fading in")

    wait_for_page_settled

    expect(opacity("fading")).to eq("1")
  end

  it "does not wait for an endless animation" do
    add_to_page('<p id="pulsing" class="pulsing">Pulsing</p>',
                "@keyframes pulse { from { opacity: 1; } to { opacity: 0.5; } } " \
                ".pulsing { animation: pulse 1s linear infinite; }")

    expect { wait_for_page_settled }.not_to raise_error
    expect(page).to have_css("#pulsing", text: "Pulsing")
  end
end
