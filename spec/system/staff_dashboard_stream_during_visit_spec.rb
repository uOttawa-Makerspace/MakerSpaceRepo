# frozen_string_literal: true

require "rails_helper"

# A live table update that reaches the staff dashboard just as the staff member
# visits the dashboard again. Turbo announces a stream render, waits for the
# next frame and only then renders it, so a visit can replace the page in
# between. The update lands on the page the visit showed, and every table on it
# is still one working DataTable.
RSpec.describe "Staff dashboard tables when a live update arrives during a visit", type: :system do
  let(:space) { create(:space) }
  let(:staff) { create(:user, :staff, space: space) }
  let(:member) { create(:user, :regular_user, name: "Late Arrival") }

  # Holds every stream render the page announces until the example releases
  # them. Added after the page scripts' listeners, so it holds whatever render
  # they set, at the moment Turbo would wait for the next frame.
  def hold_stream_renders
    page.execute_script(<<~JS)
      window.heldStreams = [];
      const released = new Promise((resolve) => { window.releaseStreams = resolve; });
      document.addEventListener("turbo:before-stream-render", (event) => {
        const render = event.detail.render;
        window.heldStreams.push(event.target.outerHTML);
        event.detail.render = async (stream) => {
          await released;
          await render(stream);
        };
      });
    JS
  end

  def held_update_for?(name)
    page.evaluate_script("window.heldStreams.some((html) => html.includes(arguments[0]))", name)
  end

  # Visits the path with Turbo in the same document and waits until the page
  # scripts' turbo:load handlers have run (this listener is added after theirs).
  def turbo_visit(path)
    page.execute_script(<<~JS, path)
      window.sameDocument = true;
      document.documentElement.dataset.visited = "";
      document.addEventListener("turbo:load", () => {
        document.documentElement.dataset.visited = "done";
      }, { once: true });
      Turbo.visit(arguments[0]);
    JS
    expect(page).to have_css("html[data-visited='done']", visible: :all)
    expect(page.evaluate_script("window.sameDocument")).to be(true)
  end

  it "shows the update on the page the visit showed, with each table built once" do
    log_in_as(staff, to: staff_dashboard_index_path)
    wait_for_app_js
    expect(page).to have_css("turbo-cable-stream-source[connected]", visible: :all)
    hold_stream_renders

    LabSession.sign_in(member, space)
    StaffDashboardChannel.broadcast_table_updates(space.id)
    wait_until("the update never reached the page") { held_update_for?("Late Arrival") }

    turbo_visit(staff_dashboard_index_path(again: 1))
    page.execute_script("window.releaseStreams()")
    wait_until("the held update was never rendered") do
      page.evaluate_script("document.querySelectorAll('turbo-stream').length").zero?
    end
    expect(JsErrorCheck.collect(page)).to eq([])

    expect(page).to have_css("#signed-in-table tbody tr", count: 1, text: "Late Arrival")
    expect(page).to have_css("#SpaceUserCount", text: /\b1\b/)
    expect(page).to have_css(".dt-container", count: 3)
    expect(page).to have_no_css(".dt-container .dt-container")
    find("#signed-in-table th", exact_text: "Name").click
    expect(page).to have_css("#signed-in-table th.dt-ordering-asc", exact_text: "Name")
  end
end
