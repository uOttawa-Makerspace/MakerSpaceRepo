# frozen_string_literal: true

require "rails_helper"

RSpec.describe TranslatedFieldsComponent, type: :component do
  def render_fields(record = JobOption.new(name: "Polish", name_fr: "Polissage"), **options)
    vc_test_controller.view_context.form_with(model: record, url: "/x") do |form|
      render_inline(described_class.new(form: form, attribute: :name, label: "Name", **options))
    end
  end

  it "renders the English field and its optional French twin side by side, with their values" do
    render_fields(required: true)

    expect(page).to have_css(".row > .col-lg-6", count: 2)
    expect(page).to have_field("Name", with: "Polish")
    expect(page.find_field("Name")[:required]).to be_present
    expect(page).to have_field("Name in French (optional)", with: "Polissage")
    expect(page.find_field("Name in French (optional)")[:required]).to be_nil
  end

  it "labels the French field in French on French pages" do
    I18n.with_locale(:fr) { render_fields }

    expect(page).to have_field("Name en français (facultatif)", with: "Polissage")
  end

  it "gives the English field its placeholder and validation message, and the French one neither" do
    render_fields(required: true, placeholder: "Write it here", invalid_feedback: "Please write it")

    expect(page.find_field("Name")[:placeholder]).to eq("Write it here")
    expect(page.find_field("Name in French (optional)")[:placeholder]).to be_nil
    expect(page).to have_css(".invalid-feedback", count: 1, text: "Please write it")
  end

  it "renders no validation message when none is given" do
    render_fields

    expect(page).to have_no_css(".invalid-feedback")
  end

  it "renders text areas" do
    render_fields(field: :text_area)

    expect(page).to have_css("textarea[name='job_option[name]']")
    expect(page).to have_css("textarea[name='job_option[name_fr]']")
  end

  it "renders rich text editors named by their labels" do
    render_fields(field: :trix_editor)

    expect(page).to have_css("trix-editor[aria-labelledby='job_option_name_label']")
    expect(page).to have_css("trix-editor[aria-labelledby='job_option_name_fr_label']")
    expect(page).to have_css("label#job_option_name_fr_label", text: "Name in French (optional)")
    expect(page).to have_no_css("trix-editor[required], trix-editor[placeholder]")
  end

  it "gives the English field and its label an id of the form's own, leaving the French field the builder's" do
    render_fields(id: "option_title")

    expect(page).to have_css("label[for=option_title]", text: "Name")
    expect(page).to have_css("input#option_title[name='job_option[name]']")
    expect(page).to have_css("input#job_option_name_fr[name='job_option[name_fr]']")
  end

  it "names a rich text editor with an id of the form's own by its label" do
    render_fields(field: :trix_editor, id: "option_editor")

    expect(page).to have_css("trix-editor#option_editor[aria-labelledby='job_option_name_label']")
    expect(page).to have_css("label#job_option_name_label[for=option_editor]")
  end

  it "wraps only the English label in the required marker when asked" do
    render_fields(marked_required: true)

    expect(page).to have_css(".required > label", count: 1, text: "Name")
    expect(page).to have_css("label", text: "Name in French (optional)")
  end

  it "renders no required marker by default" do
    render_fields

    expect(page).to have_no_css(".required")
  end

  it "refuses an unknown kind of field" do
    build = -> { described_class.new(form: nil, attribute: :name, label: "Name", field: :select) }
    expect(&build).to raise_error(ArgumentError)
  end

  it "names the English field by an aria-label and leaves out its label when given aria_label" do
    render_fields(aria_label: "Name")

    expect(page).to have_css("input#job_option_name[aria-label='Name']")
    expect(page).to have_no_css("label[for=job_option_name]")
    expect(page).to have_field("Name in French (optional)", with: "Polissage")
    expect(page).to have_no_css("input#job_option_name_fr[aria-label]")
  end
end
