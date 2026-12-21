# frozen_string_literal: true

require "rails_helper"

RSpec.describe SpacePickerComponent, type: :component do
  def render_picker(css_class: "form-select")
    render_inline(described_class.new(spaces: [["Alpha", 1], ["Beta", 2]], selected: 2, css_class: css_class))
  end

  it "renders the space select with the options, the selected space, the classes and an accessible name" do
    render_picker(css_class: "form-select fs-2")

    label = I18n.t("common.names.space")
    expect(page).to have_css("select#set_space_id[name='space_id'].form-select.fs-2[aria-label='#{label}']")
    options = page.all("option").map { |o| [o[:value], o.text, o[:selected]] }
    expect(options).to eq([["1", "Alpha", nil], ["2", "Beta", "selected"]])
  end

  it "hands changes to the space-picker controller" do
    render_picker

    expect(page).to have_css("select[data-controller='space-picker'][data-action='change->space-picker#change']")
  end
end
