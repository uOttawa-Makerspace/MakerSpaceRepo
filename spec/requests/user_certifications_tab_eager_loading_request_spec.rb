# frozen_string_literal: true

require "rails_helper"

# The certifications tab lists the highest certification of each training with its training,
# trainer and session; with Bullet raising under CI=1 a profile with several trainings that loads
# these one certification at a time fails.
RSpec.describe "Profile certifications tab",
  type: :request,
  mutant_expression: ["UsersController*", "UsersController#show"] do
  include ContentSpecHelpers

  let(:admin) { create(:user, :admin) }
  let(:learner) { create(:user, :regular_user) }

  def certify(training, level)
    session = create(:training_session, training: training, level: level, user: create(:user, :staff))
    Certification.create!(user: learner, training_session: session, level: level)
  end

  it "lists the highest certification of each of several trainings without a query per certification" do
    trainings = Array.new(3) { |i| create(:training, name_en: "Certified training #{i}") }
    certify(trainings[0], "Beginner")
    certify(trainings[0], "Advanced")
    certify(trainings[1], "Beginner")
    certify(trainings[1], "Intermediate")
    certify(trainings[2], "Beginner")
    content_login!(admin)

    get user_path(learner.username)

    expect(response).to have_http_status(:ok)
    expect(response.body.scan("Demote").size).to eq(3)
    expect(Certification.highest_certifications(learner.id).map(&:level)).to contain_exactly("Advanced", "Intermediate", "Beginner")
  end

  def certify_through_project(training, level)
    project = create(:proficient_project, training: training)
    cert = Certification.create!(user: learner, level: level)
    create(:proficient_project_session, certification: cert, proficient_project: project, user: create(:user, :staff), level: level)
  end

  # The member's own profile, counted whole: the pane reads nothing row by row.
  def queries_showing_the_member_their_profile
    content_login!(learner)
    get user_path(learner.username)
    queries = count_queries(ignore: %w[SCHEMA]) { get user_path(learner.username) }
    expect(response).to have_http_status(:ok)
    queries
  end

  def certificate_rows
    Nokogiri::HTML(response.body).css("#certifications-manager tbody tr").size
  end

  # Two of each kind first: with one, a repeated lookup is answered by the query cache and not counted.
  it "shows the member more certificates without more queries" do
    2.times { certify(create(:training), "Beginner") }
    2.times { certify_through_project(create(:training), "Beginner") }
    queries_of_four = queries_showing_the_member_their_profile
    expect(certificate_rows).to eq(4)

    certify(create(:training), "Beginner")
    certify_through_project(create(:training), "Beginner")

    expect(queries_showing_the_member_their_profile).to eq(queries_of_four)
    expect(certificate_rows).to eq(6)
  end

  def queries_reading_the_list
    count_queries(ignore: %w[SCHEMA]) do
      Certification.highest_certifications(learner.id).each do |cert|
        cert.training.localized_name
        cert.trainer.name
        cert.training_session
      end
    end
  end

  it "loads the trainings and trainers of all listed certifications in a fixed number of queries",
     mutant_expression: ["UsersController*", "UsersController#show", "Certification.highest_certifications",
                         "Certification.certifications_with_training", "Certification.preload_by_origin",
                         "Certification.highest_of"] do
    certify(create(:training), "Beginner")
    certify_through_project(create(:training), "Beginner")
    two = queries_reading_the_list

    2.times { certify(create(:training), "Intermediate") }
    certify_through_project(create(:training), "Advanced")

    expect(Certification.highest_certifications(learner.id).size).to eq(5)
    expect(queries_reading_the_list).to eq(two)
  end
end
