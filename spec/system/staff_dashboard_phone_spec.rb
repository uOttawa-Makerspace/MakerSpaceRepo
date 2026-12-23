# frozen_string_literal: true

require "rails_helper"

# The staff dashboard's tables where they are wider than the page: on a phone, upright and held sideways, and with a
# long address on a wide screen.
RSpec.describe "The staff dashboard's tables on a phone", type: :system do
  # This space has both buttons above the signed-in table.
  let(:space) { create(:space, name: "JMTS") }
  let(:staff) { create(:user, :staff, space: space) }

  before do
    long_address = "inside.person@#{(['aratherlongdepartmentname'] * 6).join('.')}.example.test"
    inside = create(:user, :regular_user, name: "Inside Person", email: long_address)
    LabSession.sign_in(inside, space)
    gone = create(:user, :regular_user, name: "Gone Person", email: "another.rather.long.address@example.test")
    create(:lab_session, user: gone, space: space, sign_in_time: 2.hours.ago, sign_out_time: 1.hour.ago)
  end

  # What a person sees of the titles and buttons above the tables: whether each is within the box its table scrolls
  # in, and that box within the screen.
  def titles_on_screen
    page.evaluate_script(<<~JS)
      [...document.querySelectorAll("#signed-in-users caption :is(#SpaceUserCount, button), #signed-out-users caption > *, .staff-newly-signed-up-users-table caption > *")]
        .map((el) => [el.getBoundingClientRect(), el.closest(".table-responsive").getBoundingClientRect()])
        .map(([title, box]) => title.width > 0 && title.left >= Math.floor(box.left) && title.right <= Math.ceil(box.right) &&
          box.left >= 0 && box.right <= window.innerWidth)
    JS
  end

  def scroll_tables_to(position)
    page.execute_script(<<~JS)
      document.querySelectorAll("main .table-responsive").forEach((box) => { box.scrollLeft = #{position}; });
    JS
  end

  def signed_in_table_wider_than_its_box
    page.evaluate_script(<<~JS)
      ((box) => box.scrollWidth > box.clientWidth)(document.querySelector("#signed-in-users").closest(".table-responsive"))
    JS
  end

  def expect_titles_on_screen_at(width, titles:)
    resize_to_width(width)
    scroll_tables_to("0")
    expect(signed_in_table_wider_than_its_box).to be(true), "at #{width}px the table needs no scrolling"
    expect(titles_on_screen).to eq([true] * titles), "at #{width}px, before scrolling"
    scroll_tables_to("box.scrollWidth")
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
        [390, 320, 667, 932, 1200, 1440].each { |width| expect_titles_on_screen_at(width, titles: 5) }
      end
    end
  end

  it "keeps them on the screen on the search page too" do
    on_phone do
      open_page(staff_dashboard_search_path(query: "Gone Person"), tables: 3)

      # the count, the two buttons and the signed-out title
      [390, 320, 667, 932, 1200, 1440].each { |width| expect_titles_on_screen_at(width, titles: 4) }
    end
  end
end
