# frozen_string_literal: true

require "rails_helper"

# The rules of spec/support/phone_check.rb, each on a small page made for it.
RSpec.describe PhoneCheck, type: :system, skip_bullet: true do
  before { resize_to_phone }

  def show(body)
    html = "<!DOCTYPE html><html><head><title>t</title></head><body style='margin: 0'>#{body}</body></html>"
    visit "data:text/html;base64,#{Base64.strict_encode64(html)}"
    expect(page).to have_css("body > *", visible: :all)
  end

  def box(name, width, content = "", style: "")
    "<div class='#{name}' style='width: #{width}px; #{style}'>#{content.presence || 'text'}</div>"
  end

  it "reports what crosses the screen edge, on either side, and nothing that fits" do
    show(box("fits", 390) + box("right", 420) + box("left", 100, style: "margin-left: -20px"))

    expect(crossing_elements).to eq(["div.right", "div.left"])
  end

  it "reports the outermost crossing element, and one inside it only when it sticks out further" do
    show(box("outer", 420, box("inside", 415) + box("further", 500, box("innermost", 500))))

    expect(crossing_elements).to eq(["div.outer", "div.further"])
  end

  it "looks at each side on its own: wider than its parent but within the screen is not further out" do
    show(box("outer", 100, box("wider", 200) + box("further", 100, style: "margin-left: -30px"),
             style: "margin-left: -20px"))

    expect(crossing_elements).to eq(["div.outer", "div.further"])
  end

  it "does not report an element that stays within what the elements around it reach together" do
    show(box("a", 500, box("b", 440, box("c", 470, style: "margin-left: 30px"), style: "margin-left: -50px")))

    expect(crossing_elements).to eq(["div.a", "div.b"])
  end

  it "skips a part that scrolls, is hidden, transparent or fixed to the screen, but not one that is clipped" do
    show(box("scrolling", 390, box("a", 500), style: "overflow-x: auto") +
         box("clipping", 390, box("clipped", 500), style: "overflow: hidden") +
         box("hidden", 500, style: "visibility: hidden") + box("transparent", 500, style: "opacity: 0") +
         box("fixed", 500, style: "position: fixed"))

    expect(crossing_elements).to eq(["div.clipped"])
  end

  it "names an element without id or class after what it is in, and writes digits in ids as N" do
    show("<div id='row_12'><table style='width: 500px'><tr><td>text</td></tr></table></div>")

    expect(crossing_elements).to eq(["div#row_N > table"])
  end
end
