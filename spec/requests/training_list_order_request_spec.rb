# frozen_string_literal: true

require "rails_helper"

# Editing a training moves its row in the database, so a list read without an order changes after an edit.
# The pages that list the trainings of a space or of a skill show them oldest first.
RSpec.describe "Order of the training lists", type: :request do
  include ContentSpecHelpers

  let(:skill) { create(:skill) }
  let!(:older) { create(:training, skill: skill, name_en: "Older training", name_fr: "Ancienne formation") }
  let!(:newer) { create(:training, skill: skill, name_en: "Newer training", name_fr: "Nouvelle formation") }
  let(:admin) { create(:user, :admin) }

  before do
    content_login!(admin)
    older.update!(description_en: "Edited after the newer one was made")
  end

  # The ids in the order the page lists them: each match of +pattern+ in the elements' +attribute+.
  def listed(selector, attribute, pattern)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).css(selector).filter_map { |element| element[attribute].to_s[pattern, 1]&.to_i }
  end

  it "lists a space's trainings oldest first on the space's admin page" do
    space = create(:space)
    space.trainings << [older, newer]
    older.update!(description_en: "Edited once more")

    get edit_admin_space_path(space)

    expect(listed("form", "action", %r{/admin/trainings/(\d+)\z})).to eq([older.id, newer.id])
  end

  it "lists a skill's trainings oldest first on the skills page" do
    get skills_development_programs_path

    expect(listed(".accordion", "id", /\Aaccordion-training-(\d+)\z/)).to eq([older.id, newer.id])
  end

  it "lists a skill's trainings oldest first on the learning module track" do
    get learning_module_track_index_path

    expect(listed(".accordion", "id", /\Aaccordion-(\d+)\z/)).to eq([older.id, newer.id])
  end

  it "lists a skill's trainings oldest first among the proficient projects" do
    [newer, older].each { |training| create(:proficient_project, training: training) }

    get proficient_projects_path

    expect(listed(".card", "id", /\Aaccordion-(\d+)\z/)).to eq([older.id, newer.id])
  end

  it "lists a skill's trainings oldest first in the volunteer's statistics" do
    get my_stats_volunteers_path

    expect(listed("#training-search-select option", "value", /\Atraining-card-(\d+)\z/)).to eq([older.id, newer.id])
  end
end
