# frozen_string_literal: true

require "rails_helper"

# The signed-in table scrolls sideways in its box. The closed certificate popups of its last row must not give
# that box room to scroll down as well.
RSpec.describe "The signed-in table's certificate popups", type: :system do
  let(:space) { create(:space, name: "Makerspace") }
  let(:staff) { create(:user, :staff, space: space, locale: "fr") }

  before do
    member = create(:user, :regular_user, name: "Certified Member", email: "certified.member@example.test",
                                          flagged: true, flag_message: "; late")
    create(:membership, user: member)
    teacher = create(:user, :admin, name: "Tess Trainer")
    ["Laser Cutting", "Shop Fundamentals"].each do |name|
      training = create(:training, name_en: name, name_fr: "#{name} (FR)").tap { |t| t.spaces << space }
      session = create(:training_session, training: training, space: space, user: teacher)
      create(:certification, user: member, training_session: session, training: training)
    end
    LabSession.sign_in(member, space)
  end

  def box_overflow(property, size)
    read = "((box) => box.scroll#{property} - box.client#{size})(document.querySelector('#signed-in-users'))"
    page.evaluate_script(read)
  end

  # A laptop, where the French headings make the table a little wider than its box.
  it "give the box no vertical scrolling" do
    page.current_window.resize_to(1280, 900)
    log_in_as(staff, to: staff_dashboard_index_path(locale: "fr"))
    wait_for_app_js
    expect(page).to have_css("main .dt-container", count: 3)
    expect(page).to have_css("#signed-in-users .cert-holder")

    expect(box_overflow("Width", "Width")).to be_positive
    expect(box_overflow("Height", "Height")).to eq(0)
  ensure
    page.current_window.resize_to(*SYSTEM_WINDOW_SIZE)
  end
end
