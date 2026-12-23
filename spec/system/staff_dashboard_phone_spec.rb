# frozen_string_literal: true

require "rails_helper"

# The staff dashboard's tables on a phone, where they are wider than the screen.
RSpec.describe "The staff dashboard's tables on a phone", type: :system do
  # This space has both buttons above the signed-in table.
  let(:space) { create(:space, name: "JMTS") }
  let(:staff) { create(:user, :staff, space: space) }

  before do
    inside = create(:user, :regular_user, name: "Inside Person", email: "a.rather.long.address@example.test")
    LabSession.sign_in(inside, space)
    gone = create(:user, :regular_user, name: "Gone Person", email: "another.rather.long.address@example.test")
    create(:lab_session, user: gone, space: space, sign_in_time: 2.hours.ago, sign_out_time: 1.hour.ago)
  end

  # What a person sees of the titles and buttons above the tables: whether each is within the screen's width.
  def titles_on_screen
    page.evaluate_script(<<~JS)
      [...document.querySelectorAll("#signed-in-users caption :is(#SpaceUserCount, button), #signed-out-users caption > *, .staff-newly-signed-up-users-table caption > *")]
        .map((el) => el.getBoundingClientRect())
        .map((box) => box.width > 0 && box.left >= 0 && box.right <= window.innerWidth)
    JS
  end

  def scroll_tables_to_their_end
    page.execute_script(<<~JS)
      document.querySelectorAll("main .table-responsive").forEach((box) => { box.scrollLeft = box.scrollWidth; });
    JS
  end

  def expect_titles_on_screen_at(width, titles:)
    resize_to_width(width)
    expect(titles_on_screen).to eq([true] * titles), "at #{width}px, before scrolling"
    scroll_tables_to_their_end
    expect(titles_on_screen).to eq([true] * titles), "at #{width}px, the tables scrolled"
  end

  def open_page(path, tables:)
    log_in_as(staff, to: path)
    wait_for_app_js
    expect(page).to have_css("main .dt-container", count: tables)
  end

  %w[en fr].each do |locale|
    it "keeps the titles and buttons of the dashboard's tables on the screen (#{locale})" do
      on_phone do
        open_page(staff_dashboard_index_path(locale: locale), tables: 3)

        # the count, the two buttons, the signed-out title and the new sign-ups title
        [390, 320].each { |width| expect_titles_on_screen_at(width, titles: 5) }
      end
    end
  end

  it "keeps them on the screen on the search page too" do
    on_phone do
      open_page(staff_dashboard_search_path(query: "Gone Person"), tables: 3)

      # the count, the two buttons and the signed-out title
      [390, 320].each { |width| expect_titles_on_screen_at(width, titles: 4) }
    end
  end
end
