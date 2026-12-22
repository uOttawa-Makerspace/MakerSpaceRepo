# frozen_string_literal: true

require "rails_helper"

# French says zero in the singular, "0 question"; English says it in the plural
# (config/locales/pluralization.rb).
RSpec.describe "Plural forms of a count" do
  def sentence(locale, count)
    I18n.t("exams.sent_to_all", locale: locale, count: count).split(/(?<=\.) /).last
  end

  it "takes the singular in French for zero and one, and the plural from two" do
    expect([0, 1, 2].map { |count| sentence(:fr, count) }).to eq(
      [
        "Chaque examen contient 0 question.",
        "Chaque examen contient 1 question.",
        "Chaque examen contient 2 questions.",
      ],
    )
  end

  it "keeps English in the singular for one only" do
    expect([0, 1, 2].map { |count| sentence(:en, count) }).to eq(
      ["Each exam has 0 questions.", "Each exam has 1 question.", "Each exam has 2 questions."],
    )
  end

  # The French rule counts whatever is below two as singular, fractions and negative numbers included.
  it "takes the singular in French below two either side of zero" do
    expect([1.5, -1, -2].map { |count| sentence(:fr, count) }).to eq(
      [
        "Chaque examen contient 1.5 question.",
        "Chaque examen contient -1 question.",
        "Chaque examen contient -2 questions.",
      ],
    )
  end
end
