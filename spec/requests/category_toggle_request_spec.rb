# frozen_string_literal: true

require "rails_helper"

# The "All / Featured" toggle of a category page names the list shown to a screen reader.
RSpec.describe "Category page toggle", type: :request, mutant_expression: "SearchController#category" do
  def current
    Nokogiri::HTML(response.body).css("[role=group] [aria-current=true]").map { |link| link.text.squish }
  end

  it "marks All projects as the current one" do
    get category_path("wearable")

    expect(current).to eq(["All projects"])
  end

  it "marks Featured projects as the current one when featured ones are listed" do
    get category_path("wearable", featured: "yes")

    expect(current).to eq(["Featured projects"])
  end
end
