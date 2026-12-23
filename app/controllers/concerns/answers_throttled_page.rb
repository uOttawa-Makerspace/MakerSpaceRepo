# frozen_string_literal: true

# The answer to a browser or script that asked too often: a request for a page gets the site's short error page,
# anything else the one plain line given.
module AnswersThrottledPage
  extend ActiveSupport::Concern

  private

  def answer_throttled(plain_line)
    return render plain: plain_line, status: :too_many_requests unless request.format.html?

    render "errors/too_many_requests", layout: "error", status: :too_many_requests
  end
end
