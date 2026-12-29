# frozen_string_literal: true

require "rails_helper"

# The captcha box of the signed-out forms. The check of its answer with Cloudflare is in
# spec/requests/signup_captcha_request_spec.rb.
RSpec.describe TurnstileHelper, type: :helper do
  def box(**options) = Nokogiri::HTML.fragment(helper.turnstile_tag(**options)).at_css("div")

  describe "#turnstile_tag" do
    it "draws the box Cloudflare and the page's script read: site key, controller and the message for a failed load" do
      widget = box

      expect(widget["class"]).to eq("cf-turnstile")
      expect(widget["data-sitekey"]).to eq("made-up-site-key")
      expect(widget["data-controller"]).to eq("turnstile")
      expect(widget["data-turnstile-unavailable-message-value"]).to eq(I18n.t("common.captcha_unavailable"))
    end

    it "keeps the caller's class, data and other attributes beside its own" do
      widget = box(class: "mt-3", id: "captcha", data: { theme: "dark" })

      expect(widget.classes).to eq(%w[cf-turnstile mt-3])
      expect([widget["id"], widget["data-theme"], widget["data-controller"]]).to eq(%w[captcha dark turnstile])
    end
  end

  describe ".verification_enabled?" do
    it "is on outside the test environment" do
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("production"))

      expect(TurnstileHelper.verification_enabled?).to be(true)
    end
  end
end
