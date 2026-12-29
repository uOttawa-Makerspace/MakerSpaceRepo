# frozen_string_literal: true

# Looks up the unexpected errors users were shown a reference code for (RecordedError.lookup): the errors of the
# reference searched for, or the latest ones when no reference is given.
class Admin::RecordedErrorsController < AdminAreaController
  def index
    @reference = params[:reference].to_s.strip.presence
    @recorded_errors = RecordedError.lookup(@reference).includes(:user)
  end
end
