# frozen_string_literal: true

require "rails_helper"

# The "new training" form on a space's admin page, sent as the page renders it.
RSpec.describe "Admin space page: new training form", type: :request,
  mutant_expression: ["Admin::SpacesController#edit", "Admin::TrainingsController#create"] do
  include SpacesSpecHelpers

  let!(:space) { create(:space, name: "Alpha") }
  let!(:skill) { create(:skill, name: "Digital") }

  before do
    sign_in_as(:admin)
    get edit_admin_space_path(space)
  end

  it "adds a training with both names and the chosen skill to the space" do
    expect do
      submit_rendered_form("form.new_training", "training[name_en]" => "Soldering", "training[name_fr]" => "Soudure")
    end.to change(Training, :count).by(1)

    training = Training.find_by!(name_en: "Soldering")
    expect([training.name_fr, training.skill, training.spaces.to_a]).to eq(["Soudure", skill, [space]])
    expect(response).to redirect_to(admin_trainings_path)
  end

  it "keeps what was typed and the space ticked when the name is already taken" do
    create(:training, name_en: "Soldering", name_fr: "Brasage")

    expect do
      submit_rendered_form("form.new_training", "training[name_en]" => "Soldering", "training[name_fr]" => "Soudure")
    end.not_to change(Training, :count)

    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML5(response.body)
    expect(page.at_css("#training_name_en")["value"]).to eq("Soldering")
    expect(page.at_css("#training_name_fr")["value"]).to eq("Soudure")
    expect(page.at_css("#training_space_ids_#{space.id}")["checked"]).to eq("checked")
    expect(flash[:alert]).to eq("The training was not created. Name en has already been taken")
  end

  it "names the French fields in French" do
    create(:training, name_en: "Brazing", name_fr: "Soudure")
    get edit_admin_space_path(space, locale: :fr)

    submit_rendered_form("form.new_training", "training[name_en]" => "Soldering", "training[name_fr]" => "Soudure")

    expect(flash[:alert]).to include("Nom en français")
    expect(flash[:alert]).not_to include("Name fr")
  end
end
