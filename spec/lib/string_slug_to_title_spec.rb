# frozen_string_literal: true

require "rails_helper"

RSpec.describe String, "#slug_to_title" do
  def title(slug)
    slug.slug_to_title(slug)
  end

  it "capitalizes each word of the slug" do
    expect(title("laser-cutting")).to eq("Laser Cutting")
  end

  it "upcases the known acronyms" do
    expect(title("3d-printing")).to eq("3D Printing")
    expect(title("cnc-machines")).to eq("CNC Machines")
    expect(title("pcb")).to eq("PCB")
  end

  it "capitalizes the second letter of the known brand names" do
    expect(title("uottawa-ipad")).to eq("uOttawa iPad")
  end

  it "leaves the small connecting words as they are" do
    expect(title("arts-of-the-mind")).to eq("Arts of the Mind")
  end

  it "keeps any word that is part of the exclusion list text, as before" do
    expect(title("an-apple")).to eq("an Apple")
  end

  it "keeps empty words and gives nothing for an empty slug" do
    expect(title("x--y")).to eq("X  Y")
    expect(title("")).to eq("")
  end
end
