# frozen_string_literal: true

# A card with a picture on top, a title that links to the thing, an optional short text and an optional footer
# (the `footer` slot). The whole card is clickable through the title link, so there is one link to the thing for
# the keyboard and a screen reader; links in the footer stay clickable above it. The picture is decorative (empty
# alt). Styles: app/javascript/stylesheets/media_card.scss.
#
# title:   plain text, escaped.
# href:    the address the title leads to.
# image:   the picture's address; nil shows the logo.
# text:    a short text under the title, three lines at most. A plain string is escaped.
# heading: the level of the title's heading, one of HEADINGS: the level under the heading the cards are listed
#          under, so a screen reader can move from card to card. An unknown value raises.
class MediaCardComponent < ViewComponent::Base
  HEADINGS = { h2: "h2", h3: "h3", h4: "h4" }.freeze
  PLACEHOLDER = "images/C_square.svg"

  renders_one :footer

  def initialize(title:, href:, image: nil, text: nil, heading: :h2)
    super()
    @title = title
    @href = href
    @image = image
    @text = text
    @heading = HEADINGS.fetch(heading)
  end

  private

  attr_reader :title, :href, :image, :text, :heading
end
