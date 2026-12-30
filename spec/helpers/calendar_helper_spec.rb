require 'rails_helper'

RSpec.describe CalendarHelper, type: :helper do
  describe "#generate_color_from_id" do
    it "gives the same colour for the same id, as rgba with the given opacity" do
      expect(generate_color_from_id("abc", 0.5)).to eq(generate_color_from_id("abc", 0.5))
      expect(generate_color_from_id("abc", 0.5)).to match(/\Argba\(\d+, \d+, \d+, 0\.5\)\z/)
    end

    it "reads a numeric id as the number and a text id from its bytes" do
      expect(generate_color_from_id("7")).to eq(generate_color_from_id(7))
      expect(generate_color_from_id("0")).to match(/\Argba/)
      expect(generate_color_from_id("7x")).to eq(generate_color_from_id("7"))
      expect(generate_color_from_id("abc")).not_to eq(generate_color_from_id("abd"))
    end

    # Ids 1, 3, 4, 6, 8, 9, 11, 50 and -7 start lighter than 3:1 and are darkened by the contrast loop; the others are not.
    pinned_colors = {
      0 => "rgba(230, 25, 25, 1.0)", 1 => "rgba(17, 166, 61, 1.0)", 2 => "rgba(149, 32, 233, 1.0)",
      3 => "rgba(154, 137, 14, 1.0)", 4 => "rgba(16, 155, 183, 1.0)", 5 => "rgba(238, 43, 148, 1.0)",
      6 => "rgba(52, 171, 13, 1.0)", 7 => "rgba(58, 50, 241, 1.0)", 8 => "rgba(241, 100, 30, 1.0)",
      9 => "rgba(10, 164, 106, 1.0)", 10 => "rgba(223, 13, 242, 1.0)", 11 => "rgba(121, 151, 7, 1.0)",
      12 => "rgba(20, 133, 245, 1.0)", 13 => "rgba(247, 24, 70, 1.0)", 50 => "rgba(189, 116, 15, 1.0)",
      99 => "rgba(220, 57, 243, 1.0)", 100 => "rgba(122, 145, 8, 1.0)", 1000 => "rgba(242, 13, 89, 1.0)",
      123_456_789 => "rgba(81, 57, 243, 1.0)", 10**15 => "rgba(8, 145, 99, 1.0)",
      -1 => "rgba(52, 110, 249, 1.0)", -7 => "rgba(16, 158, 10, 1.0)", -250 => "rgba(13, 152, 165, 1.0)",
      "abc" => "rgba(242, 33, 190, 1.0)", "abd" => "rgba(71, 145, 8, 1.0)", "" => "rgba(230, 25, 25, 1.0)",
      "007" => "rgba(58, 50, 241, 1.0)", "https://calendar.example/maker.ics" => "rgba(238, 43, 95, 1.0)"
    }

    pinned_colors.each do |id, color|
      it "gives #{id.inspect} exactly #{color}" do
        expect(generate_color_from_id(id)).to eq(color)
      end
    end

    it "puts the opacity last without changing the colour" do
      expect(generate_color_from_id(5, 0.5)).to eq("rgba(238, 43, 148, 0.5)")
    end

    it "never goes lighter than a 3:1 contrast against white, across all six hue sectors" do
      colors = (1..200).map { |i| generate_color_from_id(i) }
      colors.each do |c|
        r, g, b = c.scan(/\d+/).first(3).map(&:to_i)
        expect(contrast_with_white(r, g, b)).to be >= 3.0
      end
      expect(colors.uniq.size).to be > 100
    end
  end

  describe "#contrast_with_white" do
    it "is 1 for white and 21 for black, using both luminance branches" do
      expect(contrast_with_white(255, 255, 255)).to be_within(0.001).of(1.0)
      expect(contrast_with_white(0, 0, 0)).to be_within(0.001).of(21.0)
      expect(contrast_with_white(5, 5, 5)).to be > 15
    end
  end

  describe "#calendar_texts_data" do
    def texts(locale)
      JSON.parse(I18n.with_locale(locale) { calendar_texts_data }.fetch(:calendar_texts))
    end

    it "gives the calendar its words in English, keyed by the names the script reads" do
      english = texts(:en)

      expect(english["hints"]).to eq("closeHint" => "Close", "timeHint" => "Time", "eventHint" => "Event", "navLinkHint" => "Go to $0")
      expect(english["daysButtonHints"]).to eq("prev" => "Previous days", "next" => "Next days")
      expect(english["publishDrafts"]).to eq(
        "timeGridWeek" => "Publish This Week's Drafts", "dayGridMonth" => "Publish This Month's Drafts",
        "timeGridDay" => "Publish This Day's Drafts", "listWeek" => "Publish This Week's Drafts",
        "staffWeek" => "Publish This Week's Drafts", "staffDay" => "Publish This Day's Drafts"
      )
      expect(english).to include("showMyShiftsOnly" => "Show My Shifts Only", "hours" => "{hours} hrs", "book" => "Book")
    end

    it "gives them in French on a French page, with the same names" do
      french = texts(:fr)

      expect(french.keys).to match_array(texts(:en).keys)
      expect(french["hints"]).to include("closeHint" => "Fermer", "navLinkHint" => "Aller au $0")
      expect(french).to include("showMyShiftsOnly" => "Afficher seulement mes quarts", "book" => "Réserver")
    end
  end
end
