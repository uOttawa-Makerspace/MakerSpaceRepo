# frozen_string_literal: true

require "rails_helper"

RSpec.describe FormErrorsComponent, type: :component do
  def record_with_errors(*messages)
    Key.new.tap { |key| messages.each { |message| key.errors.add(:base, message) } }
  end

  it "renders nothing for a record without errors" do
    render_inline(described_class.new(record: Key.new, heading: "No errors"))

    expect(page).to have_no_css("#error_explanation")
    expect(page).to have_no_text("No errors")
  end

  it "lists the heading and each error message in order" do
    record = record_with_errors("First problem", "Second problem")
    render_inline(described_class.new(record: record, heading: "2 errors"))

    expect(page).to have_css("div#error_explanation h2", text: "2 errors")
    expect(page.all("#error_explanation li").map(&:text)).to eq(["First problem", "Second problem"])
    expect(page).to have_no_css("#error_explanation.container")
  end

  it "draws the box inside a container when asked" do
    render_inline(described_class.new(record: record_with_errors("Oops"), heading: "1 error", contained: true))

    expect(page).to have_css("div#error_explanation.container li", text: "Oops")
  end

  it "escapes the heading and the messages" do
    record = record_with_errors("<script>alert(1)</script> & <b>x</b>")
    render_inline(described_class.new(record: record, heading: "<i>1</i> error"))

    expect(page).to have_no_css("script, b, i")
    expect(page).to have_text("<script>alert(1)</script> & <b>x</b>")
    expect(page).to have_text("<i>1</i> error")
  end

  it "shows the messages and heading it is given in French" do
    I18n.with_locale(:fr) do
      render_inline(described_class.new(record: record_with_errors("Numéro requis"),
                                        heading: I18n.t("admin_pages.keys.errors_heading", count: 1)))
    end

    french = I18n.t("admin_pages.keys.errors_heading", count: 1, locale: :fr)
    expect(page).to have_css("#error_explanation h2", text: french)
    expect(page).to have_css("#error_explanation li", text: "Numéro requis")
    expect(page).to have_no_text(I18n.t("admin_pages.keys.errors_heading", count: 1, locale: :en))
  end

  it "does not take a class string" do
    expect { described_class.new(record: Key.new, heading: "x", class: "mt-5") }.to raise_error(ArgumentError)
  end
end
