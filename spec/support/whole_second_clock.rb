# frozen_string_literal: true

# The current time without its fraction of a second. The database keeps microseconds and a Ruby Time keeps
# nanoseconds, so a spec that writes a moment and then compares it with the stored value starts from a whole second.
module WholeSecondClock
  def whole_second_now
    Time.current.change(usec: 0)
  end
end

RSpec.configure do |config|
  config.include WholeSecondClock
end
