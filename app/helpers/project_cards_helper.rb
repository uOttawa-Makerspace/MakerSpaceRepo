# frozen_string_literal: true

# What the footer of a project's card shows.
module ProjectCardsHelper
  # The day a project was added, short in the page's language, with the full date as its hint.
  def card_date(time)
    date = time.to_date
    tag.span(l(date, format: :card), title: l(date, format: :long))
  end
end
