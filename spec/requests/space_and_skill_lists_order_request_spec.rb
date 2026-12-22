# frozen_string_literal: true

require "rails_helper"

# Lists on the space page and the training pages stay in the order their rows were made when one is edited and moves
# behind the others (see StoredRowOrder#move_to_end). Most have three rows made as Bravo, Charlie, Alpha, and Bravo
# then moves.
RSpec.describe "Space and training lists keep one order", type: :request,
  mutant_expression: ["Admin::SpacesController#edit", "User#remaining_trainings"] do
  let(:admin) { create(:user, :admin) }
  let(:space) { create(:space) }
  let(:names) { %w[Bravo Charlie Alpha] }

  before { session_login!(admin) }

  def html = Nokogiri::HTML(response.body)

  def texts(selector) = html.css(selector).map { |node| node.text.strip }

  def make_trainings(skill)
    trainings = names.map { |name| create(:training, skill: skill, name_en: name, name_fr: "#{name} FR") }
    move_to_end(trainings.first)
    trainings
  end

  it "lists a space's trainings in the order they were made" do
    space.trainings = make_trainings(create(:skill))

    get edit_admin_space_path(space)

    table = html.css("table").find { |t| t.text.include?(I18n.t("admin_area.spaces.edit.total_certifications")) }
    expect(table.css("tr td:first-child").map { |cell| cell.text.strip }).to eq(names)
  end

  it "lists a space's readers in the order they were registered" do
    readers = %w[0C 0A 0B].map { |last| create(:pi_reader, space: space, pi_mac_address: "00:00:00:00:00:#{last}") }
    move_to_end(readers.first)

    get edit_admin_space_path(space)

    expect(texts("table tr td:first-child").grep(/\A00:00:00:00:00:/)).to eq(readers.map(&:pi_mac_address))
  end

  # Three skills made as Bravo, Charlie, Alpha, then Bravo moves behind. Bravo's three trainings come first, then
  # Charlie's Delta and Alpha's Echo, so the trainings also show the order of the skills.
  def make_skills_with_trainings
    skills = names.map { |name| create(:skill, name: "Skill-#{name}") }
    move_to_end(skills.first)
    trainings = make_trainings(skills.first)
    others = %w[Delta Echo].zip(skills.drop(1))
    trainings += others.map { |name, skill| create(:training, skill: skill, name_en: name) }
    trainings.each { |training| create(:proficient_project, training: training) }
  end

  it "lists skills and their trainings in the order they were made on every page that lists them" do
    make_skills_with_trainings
    trained = /\A(Alpha|Bravo|Charlie|Delta|Echo)\z/
    trainings = names + %w[Delta Echo]
    skill_names = names.map { |name| "Skill-#{name}" }

    get my_stats_volunteers_path
    expect(texts("#training-search-select optgroup option").map { |text| text[/\A\S+/] }).to eq(trainings)
    expect(texts("[id^='training-card-'] h3")).to eq(trainings)
    expect(html.css("#training-search-select optgroup").map { |group| group["label"] }).to eq(skill_names)

    get user_path(admin.username)
    expect(texts("details details > summary > span:first-child").grep(trained)).to eq(trainings)
    expect(texts("details > summary").grep(/\ASkill-/)).to eq(skill_names)

    get learning_module_track_index_path
    expect(texts(".accordion-header h2 button").grep(trained)).to eq(trainings)
    expect(texts("h2").grep(/\ASkill-/)).to eq(skill_names)
    # the trainings the viewer holds no certification in
    expect(texts("b").grep(trained)).to eq(trainings)

    # this page prints no skill names: the order of its trainings is the order of their skills
    get proficient_projects_path
    expect(texts("button[data-bs-target^='#training-']").grep(trained)).to eq(trainings)

    get skills_development_programs_path
    expect(texts(".accordion-header button").grep(trained)).to eq(trainings)
    expect(texts("h6.accordion-header")).to eq(skill_names)
    expect(texts("b").grep(trained)).to eq(trainings)
  end
end
