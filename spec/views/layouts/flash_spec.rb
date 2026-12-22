# frozen_string_literal: true

require "rails_helper"

RSpec.describe "layouts/_flash", type: :view do
  def render_flash(messages)
    messages.each { |key, message| flash[key] = message }
    render partial: "layouts/flash"
    Capybara.string(rendered)
  end

  {
    "notice" => "alert-success",
    "alert_blue" => "alert-info",
    "alert_yellow" => "alert-warning",
    "alert" => "alert-danger",
    "alert_darkblue" => "alert-primary",
    "alert_gray" => "alert-secondary",
    "alert_darkgray" => "alert-dark",
    "alert_light" => "alert-light"
  }.each do |key, css|
    it "shows a #{key} message as a dismissible #{css} banner" do
      html = render_flash(key => "Hello")

      expect(html.find("div.alert")[:class]).to eq("alert #{css} alert-dismissible fade show col-md-12 text-center")
      expect(html).to have_css("div.alert[role='alert']", text: "Hello")
      expect(html).to have_css("div.alert > button.btn-close[data-bs-dismiss='alert'][aria-label='Close']")
    end
  end

  it "shows nothing for a key it does not know" do
    html = render_flash("debug" => "Hidden")

    expect(html).to have_no_css("div.alert")
    expect(rendered).not_to include("Hidden")
  end

  it "shows each message in the order it was set" do
    html = render_flash("alert" => "First", "notice" => "Second")

    expect(html.all("div.alert").map(&:text).map(&:strip)).to eq(%w[First Second])
  end

  it "sanitises the message: allowed markup stays, scripts go" do
    html = render_flash("notice" => %(Saved <b>now</b> <script>alert(1)</script><a href="javascript:alert(2)">x</a>))

    expect(html).to have_css("div.alert b", text: "now")
    expect(html).to have_no_css("script")
    expect(rendered).not_to include("javascript:")
  end

  it "names the close button in French on a French page" do
    I18n.with_locale(:fr) do
      expect(render_flash("notice" => "Fait")).to have_css("button.btn-close[aria-label='Fermer']")
    end
  end
end
