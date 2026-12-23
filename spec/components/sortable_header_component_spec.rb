# frozen_string_literal: true

require "rails_helper"

RSpec.describe SortableHeaderComponent, type: :component do
  it "draws a column header with a button around the words, and an arrow a screen reader skips" do
    render_inline(described_class.new("Date"))

    expect(page).to have_css("th[scope='col'] > button.table-sort-button[type='button']", text: "Date")
    expect(page).to have_css("button[data-action='table-sort#sort'] > i.table-sort-arrow[aria-hidden='true']")
  end

  it "says nothing about an order before it is used" do
    render_inline(described_class.new("Date"))

    expect(page).to have_no_css("[aria-sort]")
  end

  it "puts what the page passes on the header cell" do
    render_inline(described_class.new("Date", id: "date", class: "d-none", data: { list_target: "head" }))

    expect(page).to have_css("th#date.d-none[data-list-target='head'][scope='col']")
  end

  it "escapes the words" do
    render_inline(described_class.new("<b>x</b>"))

    expect(page).to have_no_css("b")
    expect(page).to have_css("button", text: "<b>x</b>")
  end

  it "requires words" do
    expect { described_class.new(" ") }.to raise_error(ArgumentError, "a sortable header needs a label")
  end

  it "does not take an option it does not have" do
    expect { described_class.new("Date", column: 1) }
      .to raise_error(ArgumentError, /SortableHeaderComponent takes no column\./)
  end
end
