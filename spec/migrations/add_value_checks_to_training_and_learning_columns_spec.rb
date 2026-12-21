# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117200200_add_value_checks_to_training_and_learning_columns")

RSpec.describe AddValueChecksToTrainingAndLearningColumns do
  it_behaves_like "a migration adding value checks",
                  rows: {
                    proficient_projects: -> { create(:proficient_project) },
                    training_requirements: -> { create(:training_requirement) },
                    proficient_project_sessions: -> { create(:proficient_project_session) },
                    questions: -> { create(:question) },
                    learning_modules: -> { create(:learning_module) },
                    exams: -> { create(:exam) }
                  },
                  legacy: {
                    %i[proficient_projects level] => ["General"],
                    %i[training_requirements level] => ["General"]
                  }
end
