# frozen_string_literal: true

require "rails_helper"

# The app ships Font Awesome. Bootstrap Icons is not shipped, so a "bi-" class draws nothing and leaves a gap
# where the icon should be.
RSpec.describe "Icon classes" do
  # A name can be written out, or built: "bi-#{name}", `bi-${name}`, bi-<%= name %>.
  it "uses no Bootstrap Icons class in the app's code or its texts" do
    files = Rails.root.glob("{app,config/locales}/**/*.{erb,rb,js,ts,yml}")
    using = files.select { |file| file.read.match?(/(?<![\w-])bi-[a-z0-9$<#]/) }

    expect(using.map { |file| file.relative_path_from(Rails.root).to_s }.sort).to eq([])
  end
end
