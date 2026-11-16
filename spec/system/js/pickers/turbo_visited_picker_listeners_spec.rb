# frozen_string_literal: true

require "rails_helper"

# Searchable pickers (TomSelect) are removed with their page: Turbo visits that
# leave a page and come back to it, in one document, keep the same number of
# listeners on the document however many times the page is drawn.
RSpec.describe "Picker listeners over Turbo visits", type: :system, skip_bullet: true do
  # The document's own mousedown listeners (each live picker adds one).
  def document_mousedown_listeners
    browser = page.driver.browser
    document = browser.execute_cdp("Runtime.evaluate", expression: "document")["result"]["objectId"]
    browser.execute_cdp("DOMDebugger.getEventListeners", objectId: document)["listeners"].count { |l| l["type"] == "mousedown" }
  end

  # Waits for the page's own pickers: a page Turbo shows from its cache first
  # carries a copy of the picker markup with no picker behind it.
  def expect_live_pickers(ids)
    page.document.synchronize do
      live = page.evaluate_script("#{ids.to_json}.every((id) => Boolean(document.getElementById(id)?.tomselect))")
      raise Capybara::ExpectationNotMet, "no picker on #{ids.join(', ')}" unless live
    end
  end

  def turbo_visit(path)
    page.execute_script("Turbo.visit(arguments[0])", path)
    expect(page).to have_current_path(path)
  end

  def expect_steady_listeners(path, away, ids)
    expect_live_pickers(ids)
    first_count = document_mousedown_listeners
    5.times do
      turbo_visit(away)
      expect(page).to have_no_css("##{ids.first}", visible: :all)
      turbo_visit(path)
      expect_live_pickers(ids)
    end
    expect(document_mousedown_listeners).to eq(first_count)
  end

  it "keeps the document's listeners the same over visits to the staff dashboard" do
    space = create(:space)
    log_in_as(create(:user, :staff, space: space), to: staff_dashboard_index_path)
    expect_steady_listeners(staff_dashboard_index_path, root_path, ["user_dashboard_select"])
  end

  it "keeps the document's listeners the same over visits to the new training form" do
    log_in_as(create(:user, :admin), to: new_admin_training_path)
    expect_steady_listeners(new_admin_training_path, admin_trainings_path,
                            %w[training_list_of_skills_en training_list_of_skills_fr])
  end
end
