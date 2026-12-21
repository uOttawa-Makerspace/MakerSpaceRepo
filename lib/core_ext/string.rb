# frozen_string_literal: true

class String
  # Words kept as they are. The list is matched as text, so any part of it (an, o, ", ") also keeps a word.
  SLUG_TITLE_EXCLUSIONS = "of, to, and, in, on, the, and"
  SLUG_TITLE_SPECIAL_WORDS = { "3d" => "3D", "cnc" => "CNC", "pcb" => "PCB", "uottawa" => "uOttawa", "ipad" => "iPad" }.freeze

  def slug_to_title(string)
    string
      .split("-")
      .map { |word| SLUG_TITLE_EXCLUSIONS.include?(word) ? word : SLUG_TITLE_SPECIAL_WORDS.fetch(word) { word.capitalize } }
      .join(" ")
  end
end
