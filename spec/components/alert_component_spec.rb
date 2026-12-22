# frozen_string_literal: true

require "rails_helper"

RSpec.describe AlertComponent, type: :component do
  AlertComponent::KINDS.each do |kind, css|
    it "draws a #{kind} alert as a plain box with its text" do
      render_inline(described_class.new(kind: kind)) { "Saved" }

      expect(page).to have_css("div.alert.#{css}", text: "Saved")
      expect(page.find("div.alert")[:class]).to eq("alert #{css}")
      expect(page).to have_no_css("button")
      expect(page.find("div.alert")["role"]).to be_nil
    end
  end

  it "centres the text on the centered layout" do
    render_inline(described_class.new(kind: :danger, layout: :centered)) { "Full" }

    expect(page.find("div.alert")[:class]).to eq("alert alert-danger text-center")
  end

  it "puts the flash classes after the dismissal classes on the flash layout" do
    render_inline(described_class.new(kind: :success, layout: :flash, dismissible: true)) { "Done" }

    expect(page.find("div.alert")[:class])
      .to eq("alert alert-success alert-dismissible fade show col-md-12 text-center")
  end

  it "puts the dismissal classes after the centring on the centered layout" do
    render_inline(described_class.new(kind: :info, layout: :centered, dismissible: true)) { "Note" }

    expect(page.find("div.alert")[:class]).to eq("alert alert-info text-center alert-dismissible fade show")
  end

  it "sets the role it is given" do
    render_inline(described_class.new(kind: :warning, role: "status")) { "Wait" }

    expect(page).to have_css("div.alert[role='status']")
  end

  it "escapes text that is not marked safe" do
    render_inline(described_class.new(kind: :info)) { "<script>alert(1)</script> & <b>x</b>" }

    expect(page).to have_no_css("script")
    expect(page).to have_no_css("b")
    expect(page).to have_text("<script>alert(1)</script> & <b>x</b>")
  end

  it "keeps markup the caller marked safe" do
    render_inline(described_class.new(kind: :info)) { "<b>bold</b>".html_safe }

    expect(page).to have_css("div.alert b", text: "bold")
  end

  describe "the close button" do
    it "comes before the text, dismisses the alert and is named Close" do
      render_inline(described_class.new(kind: :success, dismissible: true)) { "Done" }

      expect(page).to have_css(
        "div.alert > button.btn-close[type='button'][data-bs-dismiss='alert'][aria-label='Close']:first-child"
      )
    end

    it "is named in French on a French page" do
      I18n.with_locale(:fr) { render_inline(described_class.new(kind: :success, dismissible: true)) { "Fait" } }

      expect(page).to have_css("button.btn-close[aria-label='Fermer']")
    end

    it "is not drawn when the alert is not dismissible" do
      render_inline(described_class.new(kind: :success)) { "Done" }

      expect(page).to have_no_css("button.btn-close")
    end

    it "is replaced by the close_button slot, which comes after the text" do
      render_inline(described_class.new(kind: :info, dismissible: true)) do |alert|
        alert.with_close_button { '<a class="own-close" href="/x">x</a>'.html_safe }
        "Body"
      end

      expect(page).to have_no_css("button.btn-close")
      expect(page).to have_css("div.alert-dismissible a.own-close")
      expect(page.find("div.alert").text.squish).to eq("Body x")
    end
  end

  it "raises for a close_button slot on an alert that is not dismissible" do
    expect do
      render_inline(described_class.new(kind: :info)) do |alert|
        alert.with_close_button { "x" }
        "Body"
      end
    end.to raise_error(ArgumentError, /dismissible: true/)
  end

  describe "arguments outside the lists" do
    it "raises for an unknown kind" do
      expect { described_class.new(kind: :purple) }.to raise_error(KeyError)
    end

    it "raises for an unknown layout" do
      expect { described_class.new(kind: :info, layout: :wide) }.to raise_error(KeyError)
    end

    it "raises for an unknown role" do
      expect { described_class.new(kind: :info, role: "dialog") }.to raise_error(ArgumentError, /unknown role/)
    end

    it "does not take a class string" do
      expect { described_class.new(kind: :info, class: "mt-5") }.to raise_error(ArgumentError)
    end
  end

  describe "FLASH_KINDS" do
    it "gives every flash key a kind the component draws" do
      expect(described_class::FLASH_KINDS.values).to all(satisfy { |kind| described_class::KINDS.key?(kind) })
    end
  end
end
