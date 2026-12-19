# frozen_string_literal: true

require "rails_helper"

# The staff picker of a job order page is removed with the page: Turbo visits
# that leave and come back to the order, in one document, keep a single picker
# listening to the document, however many times the page is drawn.
RSpec.describe "Staff picker over Turbo visits", type: :system do
  let(:admin) { create(:user, :admin) }

  # The document's own mousedown listeners (each picker adds one while it lives).
  def document_mousedown_listeners
    browser = page.driver.browser
    document = browser.execute_cdp("Runtime.evaluate", expression: "document")["result"]["objectId"]
    browser.execute_cdp("DOMDebugger.getEventListeners", objectId: document)["listeners"].count { |l| l["type"] == "mousedown" }
  end

  # Waits for the order page's own picker: a page Turbo shows from its cache
  # first carries a copy of the picker markup with no picker behind it.
  def expect_live_picker(id)
    page.document.synchronize do
      live = page.evaluate_script("Boolean(document.getElementById(#{id.to_json})?.tomselect)")
      raise Capybara::ExpectationNotMet, "no picker on ##{id}" unless live
    end
  end

  # Visits the path with Turbo and waits for the visit to finish (turbo:load),
  # not only for the address or a cached preview: a visit started while the
  # previous one is still reading its page cancels it mid-read.
  def turbo_visit(path)
    page.execute_script(<<~JS, path)
      document.documentElement.dataset.visitLoaded = "false";
      document.addEventListener("turbo:load", () => { document.documentElement.dataset.visitLoaded = "true"; }, { once: true });
      Turbo.visit(arguments[0]);
    JS
    expect(page).to have_css("html[data-visit-loaded='true']", visible: :all)
    expect(page).to have_current_path(path)
  end

  it "keeps the document's listeners the same after each visit to the order" do
    seed_job_statuses!
    order = make_job_order!(owner: create(:user, :regular_user), status_key: :staff_approval)
    picker = "jo-staff-select-#{order.id}"

    log_in_as(admin, to: job_order_path(order))
    expect_live_picker(picker)
    first_count = document_mousedown_listeners

    3.times do
      turbo_visit(job_orders_path)
      expect(page).to have_no_css("##{picker}", visible: :all)
      turbo_visit(job_order_path(order))
      expect_live_picker(picker)
    end

    expect(document_mousedown_listeners).to eq(first_count)
  end
end
