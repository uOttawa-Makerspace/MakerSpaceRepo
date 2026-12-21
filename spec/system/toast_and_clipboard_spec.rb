# frozen_string_literal: true

require "rails_helper"

# The Bootstrap toast helper (src/toast.js) and the copy buttons (src/clipboard.js)
# in a real browser. navigator.clipboard.writeText is replaced by a recorder so
# the copied text can be asserted without clipboard permissions.
RSpec.describe "Toasts and copy buttons", type: :system do
  # The browser asks for reduced motion, as a user who turned animations off
  # does, so Bootstrap shows a toast or popover fully opaque as soon as it gets
  # `.show`. Otherwise the element starts at opacity 0 and fades in over the
  # frames Chrome draws; WebDriver counts opacity 0 as hidden, so a browser that
  # draws no frames for the whole wait fails the match although the toast was
  # shown. Cleared afterwards because the Chrome session is reused.
  before do
    page.driver.browser.execute_cdp(
      "Emulation.setEmulatedMedia", features: [{ name: "prefers-reduced-motion", value: "reduce" }]
    )
  end

  after { page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: []) }

  def record_clipboard_writes
    page.execute_script(<<~JS)
      window.clipboardWrites = [];
      Object.defineProperty(navigator, "clipboard", {
        configurable: true,
        value: { writeText: (text) => { window.clipboardWrites.push(text); return Promise.resolve(); } },
      });
    JS
  end

  def clipboard_writes
    page.evaluate_script("window.clipboardWrites")
  end

  describe "toast when changing the staff space fails" do
    let(:space) { create(:space) }
    let(:staff) { create(:user, :staff, space: space) }

    before do
      log_in_as(staff, to: staff_dashboard_index_path)
    end

    def choose_space_again
      page.execute_script(<<~JS)
        document.getElementById("set_space_id").dispatchEvent(new Event("change", { bubbles: true }))
      JS
    end

    it "shows the server's error message in a Bootstrap toast" do
      page.execute_script(<<~JS)
        window.fetch = () => Promise.resolve(new Response(JSON.stringify({ error: "Space is closed" }), { status: 422 }));
      JS
      choose_space_again

      expect(page).to have_css("#toast-container .toast.text-bg-danger.show", text: "Space is closed")
    end

    it "falls back to a generic message and can be closed" do
      page.execute_script(<<~JS)
        window.fetch = () => Promise.resolve(new Response("{}", { status: 500 }));
      JS
      choose_space_again

      expect(page).to have_css("#toast-container .toast.show", text: I18n.t("errors.generic.request_failed"))
      find("#toast-container .toast.show .btn-close").click
      expect(page).to have_no_css("#toast-container .toast")
    end

    it "shows a success toast with a link when a server response asks for one" do
      page.execute_script(<<~JS)
        document.dispatchEvent(new CustomEvent("toast:show", {
          detail: { message: "Item added to Cart. Go to ", type: "success", link: { text: "Checkout", href: "/carts" } },
        }));
      JS

      expect(page).to have_css(
        "#toast-container .toast.text-bg-success.show",
        text: "Item added to Cart. Go to Checkout"
      )
      expect(page).to have_link("Checkout", href: "/carts")
    end
  end

  describe "copy button on the discount codes page" do
    let(:user) { create(:user, :volunteer_with_dev_program) }
    let!(:coupon) { create(:coupon_code, :claimed, user: user, code: "SAVE-1234") }

    before do
      log_in_as(user, to: discount_codes_path)
      record_clipboard_writes
    end

    it "copies the code and shows the copied popover" do
      find(".clipboard-btn", text: "Copy").click

      expect(clipboard_writes).to eq(["SAVE-1234"])
      expect(page).to have_css(".popover", text: "Copied!")
    end
  end

  describe "copy buttons on the volunteer emails page" do
    let(:staff) { create(:user, :staff) }
    let!(:volunteer) { create(:user, :volunteer_with_volunteer_program, email: "vol-one@example.com") }

    before do
      log_in_as(staff, to: emails_volunteers_path)
      record_clipboard_writes
    end

    it "copies the emails listed on the page" do
      click_on "Copy All Emails"

      expect(clipboard_writes.size).to eq(1)
      expect(clipboard_writes.first).to include("vol-one@example.com")
    end
  end

  describe "copy button when the browser refuses the copy" do
    let(:user) { create(:user, :volunteer_with_dev_program) }
    let!(:coupon) { create(:coupon_code, :claimed, user: user, code: "SAVE-1234") }

    before { log_in_as(user, to: discount_codes_path) }

    it "shows a toast that the text could not be copied" do
      page.execute_script(<<~JS)
        Object.defineProperty(navigator, "clipboard", {
          configurable: true,
          value: { writeText: () => Promise.reject(new Error("denied")) },
        });
      JS
      find(".clipboard-btn", text: "Copy").click

      expect(page).to have_css("#toast-container .toast.text-bg-danger.show", text: I18n.t("errors.generic.copy_failed"))
    end
  end

  describe "demoting a certification when the request fails" do
    let(:admin) { create(:user, :admin) }

    before do
      create(:certification, :basic_training, user: admin)
      log_in_as(admin, to: user_path(admin.username))
    end

    it "shows a toast with the generic text instead of staying silent", skip_bullet: true do
      page.execute_script(<<~JS)
        window.fetch = () => Promise.resolve(new Response("<html></html>", { status: 500, headers: { "X-Request-Id": "0123456789abcdef" } }));
      JS
      page.execute_script("document.querySelector('.demote-button').click()")

      expect(page).to have_css(
        "#toast-container .toast.text-bg-danger.show",
        text: "#{I18n.t("errors.generic.request_failed")} [01234567]"
      )
    end
  end
end
