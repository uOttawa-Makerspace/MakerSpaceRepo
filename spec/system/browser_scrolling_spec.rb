# frozen_string_literal: true

require "rails_helper"

# The page asks for smooth scrolling (Bootstrap's `scroll-behavior: smooth`), so
# a scroll the page or chromedriver makes is animated. Every click in a browser
# spec scrolls its element into view instantly first, and blurs a focused field
# the scroll left out of the window (spec/support/click_in_view.rb), so the
# press cannot land while the page is still moving. The page itself does not
# move its content when it is scrolled.
RSpec.describe "Test browser scrolling", type: :system do
  def scroll_result(behaviour)
    page.evaluate_script(<<~JS)
      (function () {
        var root = document.documentElement;
        window.scrollTo({ top: 0, behavior: "instant" });
        var target = Math.min(300, root.scrollHeight - window.innerHeight);
        window.scrollTo({ top: target#{behaviour} });
        return [getComputedStyle(root).scrollBehavior, target, window.scrollY];
      })()
    JS
  end

  before do
    visit root_path
    expect(page).to have_css("img[alt='CEED Logo']")
  end

  it "animates a scroll that names no behaviour, as the page asks for smooth scrolling" do
    css, target, reached = scroll_result("")
    expect(css).to eq("smooth")
    expect(target).to be > 0
    expect(reached).to be < target
  end

  it "lands an instant scroll at once" do
    _css, target, reached = scroll_result(', behavior: "instant"')
    expect(target).to be > 0
    expect(reached).to eq(target)
  end

  # The top of the page's main content, measured from the top of the document,
  # once the page has handled its last scroll and every transition has ended.
  def settled_content_top
    page.evaluate_async_script(<<~JS)
      var done = arguments[0];
      requestAnimationFrame(function () {
        requestAnimationFrame(function () {
          var ends = document.getAnimations().map(function (animation) {
            return animation.finished.catch(function () {});
          });
          Promise.all(ends).then(function () {
            var main = document.querySelector("#main-content");
            done(Math.round(main.getBoundingClientRect().top + window.scrollY));
          });
        });
      });
    JS
  end

  def scroll_to_y(top)
    page.execute_script("window.scrollTo({ top: arguments[0], behavior: 'instant' })", top)
  end

  # A press is aimed at the place its element had just after the scroll, so the
  # page must not move by itself while or after it scrolls.
  it "keeps the content in its place when the page is scrolled past the header and back" do
    log_in_as(create(:user, :regular_user), to: new_project_proposal_path)
    wait_for_app_js
    scroll_to_y(0)
    at_the_top = settled_content_top
    scroll_to_y(500)
    expect(settled_content_top).to eq(at_the_top)
    expect(page.evaluate_script("window.scrollY")).to eq(500)
    scroll_to_y(0)
    expect(settled_content_top).to eq(at_the_top)
  end

  def added_file_rows = ".input-group:has(> #new-file-input) ~ .input-group > button.btn-danger"

  # The project proposal form's add-file button is far below the fold. Pressed
  # without being in view, chromedriver's own smooth scroll makes the first
  # press fail as intercepted, which only a retry within the wait recovers.
  # This pin guards the hook's instant scroll.
  it "presses a button below the fold on the first try" do
    log_in_as(create(:user, :regular_user), to: new_project_proposal_path)
    wait_for_app_js
    button = find_button("new-file-input")
    using_wait_time(0) { button.click }
    expect(page).to have_css(added_file_rows, count: 1)
  end

  # Headless Chrome scrolls the page back to its focused element on the first
  # mouse input after a page load. The project proposal form autofocuses its
  # first field, so a press on its add-file button far below would land while
  # the page scrolls back up, unless the autofocused field is blurred first. A
  # press with a delay is made as a pointer action, whose move to the button
  # takes a quarter of a second, long enough for that scroll to carry the
  # button away from under it every time. This pin guards the hook's blur: it
  # fails without it even with the instant scroll, while with no hook at all
  # it passes, as Capybara's own out-of-bounds retry scrolls and moves the
  # pointer first (the first-try pin covers that state).
  it "keeps a button below an autofocused field under the pointer on the first mouse input" do
    log_in_as(create(:user, :regular_user), to: new_project_proposal_path)
    wait_for_app_js
    find_button("new-file-input").click(delay: 0.01)
    expect(page).to have_css(added_file_rows, count: 1)
  end
end
