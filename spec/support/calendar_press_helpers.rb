# frozen_string_literal: true

# Presses on a calendar dialog's save button, for the calendar page-script system specs.
module CalendarPressHelpers
  # Double-clicks `button` and waits for its dialog to close and the calendar to fetch again; returns how often the
  # page asked a question and how many saves the server got.
  def double_press(button, dialog)
    page.execute_script("window.asked = 0; window.confirm = () => { window.asked += 1; return false }")
    methods = methods_until_refetched do
      button.double_click
      expect(page).to have_no_css("#{dialog}.show")
    end
    [page.evaluate_script("window.asked"), methods.count("PATCH")]
  end

  # Presses `button`, waits for the answer that closes its dialog, and presses it again while the dialog still fades:
  # the fade is held until then. Returns how many forms the page sent.
  def press_again_while_closing(button, dialog)
    count_the_forms
    hold_the_fade_of(dialog)
    button.click
    expect(page).to have_css("#{dialog}:not(.show)")
    wait_for_the_answers
    button.click
    wait_for_the_answers
    end_the_fade_of(dialog)
    page.evaluate_script("window.sent")
  end

  # Presses `button`, and again once the server has answered and before the page has drawn the answer: drawing is held
  # until then. Returns how many forms the page sent.
  def press_again_before_the_answer_is_drawn(button, dialog)
    count_the_forms
    hold_the_drawing
    button.click
    wait_for_the_answers
    expect(page).to have_css("#{dialog}.show [type=submit]#save_button:enabled")
    button.click
    wait_for_the_answers
    draw_what_was_held
    expect(page).to have_no_css("#{dialog}.show")
    page.evaluate_script("window.sent")
  end

  private

  # The methods of the requests the server got from the block's save on, once the calendar has fetched again.
  def methods_until_refetched
    requests = []
    note = ->(*, payload) { requests << [payload[:method], payload[:format]] }
    ActiveSupport::Notifications.subscribed(note, "process_action.action_controller") do
      yield
      wait_until("expected the calendar to fetch again") do
        requests.drop_while { |method, _| method != "PATCH" }.include?(["GET", :json])
      end
    end
    requests.map(&:first)
  end

  def count_the_forms
    page.execute_script(<<~JS)
      window.sent = 0; window.answered = 0;
      document.addEventListener("turbo:submit-start", () => window.sent++);
      document.addEventListener("turbo:submit-end", () => window.answered++);
    JS
  end

  def hold_the_drawing
    page.execute_script(<<~JS)
      window.holding = true; window.held = [];
      document.addEventListener("turbo:before-stream-render", (event) => {
        if (!window.holding) return;
        const { render } = event.detail;
        event.detail.render = async (stream) => {
          if (window.holding) await new Promise((draw) => window.held.push(draw));
          await render(stream);
        };
      });
    JS
  end

  def draw_what_was_held
    page.execute_script("window.holding = false; window.held.splice(0).forEach((draw) => draw())")
  end

  # Keeps the dialog from finishing its closing fade.
  def hold_the_fade_of(dialog)
    page.execute_script(<<~JS, dialog)
      const style = document.createElement("style");
      style.textContent = `${arguments[0]}.fade { transition: opacity 600s linear !important; }`;
      document.head.append(style);
    JS
  end

  def wait_for_the_answers
    wait_until("expected every form to be answered") do
      page.evaluate_script("window.answered > 0 && window.answered === window.sent")
    end
  end

  def end_the_fade_of(dialog)
    page.execute_script("document.querySelector(arguments[0]).dispatchEvent(new Event('transitionend'))", dialog)
    expect(page).to have_css(dialog, visible: :hidden)
  end
end

RSpec.configure do |config|
  config.include CalendarPressHelpers, type: :system
end
