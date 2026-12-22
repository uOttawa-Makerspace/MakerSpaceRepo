# frozen_string_literal: true

require "rails_helper"

# The popups that show on hover in the training session tables, inside TableComponent's box.
RSpec.describe "Popups in a table that can scroll", type: :system do
  let(:space) { create(:space, name: "Makerspace") }
  let(:admin) { create(:user, :admin, name: "Alex Admin", space_id: space.id) }
  let(:training) { create(:training, name_en: "Introduction to Additive Manufacturing", spaces: [space]) }
  let(:member) { create(:user, :regular_user, name: "Priyadarshini Venkataraghavan") }
  let(:session) { create(:training_session, user: admin, space: space, training: training, level: "Beginner") }

  before do
    # Enough users that the popup listing them reaches below the table's last row.
    session.users << member << create_list(:user, 15, :regular_user)
    create(:certification, user_id: member.id, training_session: session, training: training)
    LabSession.create!(user: member, space: space, sign_in_time: 1.hour.ago, sign_out_time: 5.hours.from_now)
    log_in_as(admin)
  end

  # Below 1200px, where the box scrolls a table wider than it.
  def narrow
    page.current_window.resize_to(1024, 800)
    wait_until("1024px wide") { page.evaluate_script("window.innerWidth") == 1024 }
    yield
  ensure
    page.current_window.resize_to(*SYSTEM_WINDOW_SIZE)
  end

  def open_page(path)
    visit path
    wait_for_built_page
    page.execute_script("document.documentElement.style.scrollBehavior = 'auto'")
  end

  def box_scrolls_down?
    page.evaluate_script(<<~JS)
      (function (box) { return box.scrollHeight > box.clientHeight; })(document.querySelector(".table-scroll"))
    JS
  end

  def hover(trigger)
    target = find(trigger, match: :first)
    scroll_to(target, align: :center)
    target.hover
  end

  { "certifications of the users inside" => [:new_staff_training_session_path, ".cert-name", "#cert-details"],
    "users of a past session" => [:staff_training_sessions_path, ".users-count", "#sesh-users"] }
    .each do |what, (path, trigger, popup)|
    it "gives the #{what} no room to scroll to until hovered" do
      narrow do
        open_page(public_send(path))

        expect(page).to have_css(popup, visible: :hidden)
        expect(box_scrolls_down?).to be(false)
        hover(trigger)
        expect(page).to have_css(popup, visible: :visible)
      end
    end
  end
end
