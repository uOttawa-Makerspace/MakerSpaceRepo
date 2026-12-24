# frozen_string_literal: true

require "rails_helper"

# How every form-builder field shows its attribute's errors (config/initializers/forms.rb): Bootstrap's is-invalid,
# aria-invalid, and the messages in an .invalid-feedback the field's aria-describedby names.
RSpec.describe FieldErrorMarkup do
  let(:view) { ApplicationController.new.view_context }
  let(:user) { User.new.tap { |record| record.errors.add(:name, "is too long") } }

  it "marks the field and names its messages after any description it already has", :aggregate_failures do
    html = Nokogiri::HTML5.fragment(
      view.text_field(:user, :name, object: user, class: "form-control", aria: { describedby: "name_hint" })
    )
    field = html.at_css("input")
    expect(field["class"]).to eq("is-invalid form-control")
    expect(field["aria-invalid"]).to eq("true")
    expect(field["aria-describedby"]).to eq("name_hint user_name_error")
    expect(html.at_css("#user_name_error.invalid-feedback").text).to eq("is too long")
  end

  it "adds the class and the description to a field that has neither" do
    field = Nokogiri::HTML5.fragment(view.text_field(:user, :name, object: user)).at_css("input")
    expect(field.to_h.slice("class", "aria-describedby"))
      .to eq("class" => "is-invalid", "aria-describedby" => "user_name_error")
  end

  def feedback_markup
    Nokogiri::HTML5.fragment(view.text_field(:user, :name, object: user)).css(".invalid-feedback").map(&:inner_html)
  end

  it "shows one message as it is" do
    expect(feedback_markup).to eq(["is too long"])
  end

  it "puts two fragments on their own lines, saying a repeated one once and skipping a blank one" do
    ["is reserved", "is too long", ""].each { |message| user.errors.add(:name, message) }

    expect(feedback_markup).to eq(["is too long<br>is reserved"])
  end

  it "puts two whole sentences on their own lines" do
    user.errors.clear
    ["Please enter your name.", "The name is taken."].each { |message| user.errors.add(:name, message) }

    expect(feedback_markup).to eq(["Please enter your name.<br>The name is taken."])
  end

  it "marks a field without an id as invalid and shows its messages, with nothing to link them" do
    html = Nokogiri::HTML5.fragment(view.text_field(:user, :name, object: user, id: nil))
    expect(html.at_css("input").to_h.slice("aria-invalid", "aria-describedby")).to eq("aria-invalid" => "true")
    expect(html.at_css(".invalid-feedback").to_h).to eq("class" => "invalid-feedback")
  end

  it "only marks a label" do
    html = Nokogiri::HTML5.fragment(view.label(:user, :name, "Name", object: user))
    expect(html.at_css("label").to_h).to eq("class" => "is-invalid", "for" => "user_name")
    expect(html.css(".invalid-feedback")).to be_empty
  end

  it "escapes markup in a message" do
    user.errors.add(:name, "<script>x</script>")
    expect(view.text_field(:user, :name, object: user)).not_to include("<script>")
  end
end
