# frozen_string_literal: true

require "rails_helper"

# The dashboard loads its tables when its live subscription is confirmed. A
# table update broadcast while that load is still on its way is newer than the
# load, and the load arriving afterwards must not replace it.
RSpec.describe "Staff dashboard tables when a load arrives after a broadcast", type: :system do
  let(:space) { create(:space) }
  let(:staff) { create(:user, :staff, space: space) }

  # Makes the next load of the tables wait in the browser after the server has
  # answered it, until the example releases it.
  def hold_next_table_load
    page.execute_script(<<~JS)
      const original = window.fetch;
      window.releaseTableLoad = null;
      window.fetch = async (...args) => {
        const response = await original(...args);
        if (!String(args[0]).includes("refresh_tables")) return response;
        window.fetch = original;
        window.heldTableLoad = true;
        await new Promise((resolve) => { window.releaseTableLoad = resolve; });
        return response;
      };
      const source = document.querySelector("turbo-cable-stream-source");
      source.removeAttribute("connected");
      source.setAttribute("connected", "");
    JS
    wait_until("the table load never reached the browser") { page.evaluate_script("window.heldTableLoad === true") }
  end

  it "keeps a member who signed in after the held load was answered" do
    create(:lab_session, space: space, user: create(:user, :regular_user, name: "Zoe Zephyr"),
                         sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    log_in_as(staff, to: staff_dashboard_index_path)
    expect(page).to have_css("turbo-cable-stream-source[connected]", visible: :all)
    expect(page).to have_css("#signed-in-table tbody tr", count: 1)

    hold_next_table_load
    create(:lab_session, space: space, user: create(:user, :regular_user, name: "Mia Middle"),
                         sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    StaffDashboardChannel.broadcast_table_updates(space.id)
    expect(page).to have_css("#signed-in-table tbody tr", text: "Mia Middle")

    page.execute_script("window.releaseTableLoad()")
    expect(page).to have_css("#signed-in-table tbody tr", count: 2)
    expect(page).to have_css("#signed-in-table tbody tr", text: "Mia Middle")
  end
end
