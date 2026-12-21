# frozen_string_literal: true

require "rails_helper"

# Searching repositories in English and French: words, stems and accents, the last word as a prefix, typos in
# titles, and every-word matches before any-word ones.
RSpec.describe Repository::Search do
  def repository(title, description = "Plain text")
    create(:repository, title: title, description: description)
  end

  def search(text) = Repository.search(text).to_a

  it "finds a word anywhere in a long description" do
    found = repository("Weather Box", "A small box for the garden. It reads the wind, the rain and the light every " \
                                      "minute, logs them to a memory card and draws a chart on a screen by the door. " \
                                      "It runs on an Arduino.")

    expect(search("arduino")).to eq([found])
  end

  it "matches English and French forms of a word, with or without accents" do
    printer = repository("Imprimante 3D", "Une imprimante pour le laboratoire")
    cutting = repository("Découpe Laser", "Laser cutting")
    english = repository("Printer Stand", "Holds the printers")

    expect(search("imprimantes")).to eq([printer])
    expect(search("decoupe")).to eq([cutting])
    expect(search("découpe")).to eq([cutting])
    expect(search("printers")).to eq([english])
    expect(search("robotique")).to be_empty
  end

  it "leaves out words that either language ignores" do
    sensor = repository("Capteur température", "Mesure la température")

    expect(search("capteur de température")).to eq([sensor])
    expect(search("the de la")).to be_empty
  end

  it "matches the last word as a prefix once it has three letters" do
    board = repository("Kit", "An Arduino board")

    expect(search("ard")).to eq([board])
    expect(search("ar")).to be_empty
    expect(search("ard kit")).to eq([board])
  end

  it "matches only the first 20 words of a very long text" do
    drone = repository("Drone", "Carbon frame")
    robot = repository("Robot", "Servo arm")
    text = (["drone"] + (["zzz"] * 19) + (["robot"] * 2980)).join(" ")

    expect(search(text)).to eq([drone])
    expect(search(text)).not_to include(robot)
  end

  it "finds a title close to a mistyped text" do
    basics = repository("Arduino Basics", "Getting started")

    expect(search("arduion")).to eq([basics])
  end

  it "finds nothing, without an error, for a text with no words" do
    repository("Laser Cutter", "Cuts wood")

    ["!!!", "'; --", "\\\\", "%_"].each { |text| expect(search(text)).to be_empty }
  end

  it "lists the repositories with every word first, then those with any of them while fewer than a page match" do
    both = repository("Découpe laser du bois", "Atelier")
    english = repository("Laser engraving", "Wood")
    french = repository("Découpe du carton", "Atelier")

    expect(search("découpe laser").first).to eq(both)
    expect(search("découpe laser")).to contain_exactly(both, english, french)
  end

  it "lists only the repositories with every word once they fill a page" do
    12.times { |n| repository("Laser Cutter #{n}", "Cuts wood") }
    engraving = repository("Laser engraving", "Wood")

    expect(search("laser cutter").size).to eq(12)
    expect(search("laser cutter")).not_to include(engraving)
    expect(Repository.search("laser cutter").count(:all)).to eq(12)
  end

  it "puts title matches above description matches, then the closest title" do
    in_description = repository("Frame", "Made for a drone")
    longer_title = repository("Drone Frame Kit", "Carbon")
    in_title = repository("Drone", "Carbon")

    expect(search("drone")).to eq([in_title, longer_title, in_description])
  end

  it "keeps an order already chosen and uses relevance for its ties" do
    older = repository("Drone", "Carbon").tap { |repo| repo.update_columns(like: 3) }
    tied = repository("Drone Frame Kit", "Carbon").tap { |repo| repo.update_columns(like: 3) }
    liked = repository("Frame", "Made for a drone").tap { |repo| repo.update_columns(like: 9) }

    expect(Repository.order(like: :desc).search("drone").to_a).to eq([liked, older, tied])
  end
end
