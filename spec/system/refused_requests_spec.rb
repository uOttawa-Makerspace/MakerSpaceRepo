# frozen_string_literal: true

require "rails_helper"

# A request the server refuses is said on the page, and what was there stays: the badge search, the order item
# dialogs and the quick access pin. The person search of room booking is in sub_space_booking_admin_spec.rb.
RSpec.describe "Refused requests", type: :system, skip_bullet: true, js_errors: :allow do
  let(:admin) { create(:user, :admin) }

  def expect_error_toast(text)
    expect(page).to have_css(".toast", text: text)
  end

  describe "the badge search" do
    before do
      { "Cut & Sew" => "cutter", "Cut Metal" => "welder" }.each do |name, username|
        training = create(:training, name_en: name, has_badge: true)
        create(:certification, user: create(:user, username: username), training: training)
      end
      log_in_as(admin, to: badges_path)
      wait_for_app_js
      expect(page).to have_css(".badge_list", text: "Cut Metal")
    end

    # One key release for the whole text: the box asks on every key and draws whichever answer comes last.
    def search(text)
      page.execute_script(<<~JS, text)
        const box = document.querySelector("#search_bar");
        box.value = arguments[0];
        box.dispatchEvent(new KeyboardEvent("keyup", { bubbles: true }));
      JS
    end

    it "searches for the whole text, also past an ampersand" do
      search("Cut &")
      expect(page).to have_css(".badge_list", text: "Cut & Sew")
      expect(page).to have_no_css(".badge_list", text: "Cut Metal")
    end

    it "keeps the list and says so when the search is refused" do
      allow_any_instance_of(BadgesController).to receive(:paginate_badges).and_raise(ActiveRecord::RecordNotFound)
      search("Sew")
      expect_error_toast("The request failed")
      expect(page).to have_css(".badge_list", text: "Cut Metal")
    end
  end

  describe "after the session has ended" do
    let!(:order_item) { create(:order_item, status: "Waiting for approval") }

    def end_session
      page.driver.browser.manage.delete_all_cookies
    end

    it "keeps the badge list and says so, instead of drawing the sign in page into it" do
      create(:certification, training: create(:training, name_en: "Cut Metal", has_badge: true))
      log_in_as(admin, to: badges_path)
      wait_for_app_js
      expect(page).to have_css(".badge_list", text: "Cut Metal")
      end_session
      page.execute_script(<<~JS)
        const box = document.querySelector("#search_bar");
        box.value = "Cut";
        box.dispatchEvent(new KeyboardEvent("keyup", { bubbles: true }));
      JS
      expect_error_toast("You may have been signed out")
      expect(page).to have_css(".badge_list", text: "Cut Metal")
      expect(page).to have_no_css(".badge_list input[type='password']")
    end

    it "leaves the order item dialog closed and says so" do
      log_in_as(admin, to: requests_proficient_projects_path)
      wait_for_app_js
      expect(page).to have_button("Show")
      end_session
      click_button "Show"
      expect_error_toast("You may have been signed out")
      expect(page).to have_no_css("#order-item-modal", visible: :visible)
    end
  end

  describe "an order item dialog" do
    let!(:order_item) { create(:order_item, status: "Waiting for approval") }

    it "stays closed and says so when the item cannot be loaded" do
      log_in_as(admin, to: requests_proficient_projects_path)
      wait_for_app_js
      expect(page).to have_button("Show")
      OrderItem.where(id: order_item.id).delete_all
      click_button "Show"
      expect_error_toast("The request failed")
      expect(page).to have_no_css("#order-item-modal", visible: :visible)
    end
  end

  describe "the quick access pin" do
    before { log_in_as(admin) }

    def pin_page(path)
      visit path
      wait_for_app_js
      find("#add-new-quick-access a").click
    end

    it "says why a page cannot be pinned" do
      pin_page(user_path(create(:user).username))
      expect_error_toast("Quick access link not created")
      expect(QuickAccessLink.count).to eq(0)
    end

    # Pinned in another tab since this page was opened. The page has no JSON answer to follow a redirect to, and
    # the reason is said once, not again on the next page.
    it "says why, on a page that only answers HTML, and only there" do
      visit new_discount_code_path
      wait_for_app_js
      create(:quick_access_link, user: admin, path: new_discount_code_path)
      find("#add-new-quick-access a").click
      expect_error_toast("Quick access link not created")
      expect(QuickAccessLink.where(user: admin).count).to eq(1)

      visit badges_path
      wait_for_app_js
      expect(page).to have_no_text("Quick access link not created")
    end

    it "says so when the request to pin fails" do
      allow_any_instance_of(QuickAccessLinksController).to receive(:create).and_raise(ActiveRecord::RecordNotFound)
      pin_page(new_discount_code_path)
      expect_error_toast("That page or record could not be found")
      expect(QuickAccessLink.count).to eq(0)
    end

    it "pins a page and shows its link" do
      pin_page(new_discount_code_path)
      expect(page).to have_css("#quick-access-bar", text: "Unpin")
      expect(QuickAccessLink.where(user: admin).pluck(:path)).to eq([new_discount_code_path])
    end
  end
end
