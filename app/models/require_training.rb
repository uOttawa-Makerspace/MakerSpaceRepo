# frozen_string_literal: true

class RequireTraining < ApplicationRecord
  belongs_to :volunteer_task
  belongs_to :training
end
