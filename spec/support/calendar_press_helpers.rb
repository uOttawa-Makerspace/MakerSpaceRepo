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
end

RSpec.configure do |config|
  config.include CalendarPressHelpers, type: :system
end
