# frozen_string_literal: true

require "rails_helper"

# Each signed-in row lists the user's certifications: in most spaces only those for trainings
# given in that space, in the CEED space all of them. Every response that renders the signed-in
# rows (the page, the refresh_tables JSON and the live broadcast) shows the same ones, without
# loading each row's certifications one by one.
RSpec.describe "Staff dashboard certifications column",
  type: :request,
  mutant_expression: ["Space#with_signed_in_row_data", "User#certifications_in", "StaffDashboardChannel.table_locals"] do
  include StaffDashboardSpecHelpers
  include_context "with test cable adapter"

  let(:elsewhere) { create(:space) }
  let(:here_training) { create(:training, name_en: "Laser Cutting Here") }
  let(:both_training) { create(:training, name_en: "Soldering Here And There") }
  let(:there_training) { create(:training, name_en: "Welding Only There") }
  let(:visitor) { create(:user, :regular_user) }
  let(:neighbour) { create(:user, :regular_user) }
  let(:stranger) { create(:user, :regular_user) }

  def certify(user, training, space)
    session = create(:training_session, training: training, space: space)
    create(:certification, user: user, training_session: session, training: training)
  end

  def cert_names(html, user)
    row = Nokogiri::HTML(html).at_css("tr[data-user-id='#{user.id}']")
    row.css(".cert-holder").map { |holder| holder.children.first.text.strip }
  end

  # How many times a response reads the certification tables, with each of its rows.
  def certification_reads(&)
    selects_on("certifications", "training_sessions", "trainings", "spaces", "proficient_project_sessions", &)
  end

  shared_examples "the signed-in rows of every response" do
    let!(:staff) { sign_in_as(:staff, space: space) }

    def add_signed_in_user_with_certifications
      user = create(:user, :regular_user)
      sign_in_session(user, space)
      certify(user, here_training, space)
      certify(user, there_training, elsewhere)
    end

    before do
      here_training.spaces << space
      both_training.spaces << space << elsewhere
      there_training.spaces << elsewhere
      [visitor, neighbour].each do |user|
        sign_in_session(user, space)
        certify(user, here_training, space)
        certify(user, both_training, space)
        certify(user, there_training, elsewhere)
      end
      # holds a certification only for a training given elsewhere
      sign_in_session(stranger, space)
      certify(stranger, there_training, elsewhere)
    end

    it "renders them on the dashboard page" do
      get staff_dashboard_index_path

      expect(response).to have_http_status(:ok)
      check_rows(response.body)
    end

    it "renders them in the refresh_tables JSON" do
      get "/staff_dashboard/refresh_tables"

      check_rows(json["signed_in"])
    end

    it "renders them in the live table broadcast" do
      expect { StaffDashboardChannel.broadcast_table_updates(space.id) }
        .to have_broadcasted_to(StaffDashboardChannel.table_stream(space.id, :en)).from_channel(Turbo::StreamsChannel).with { |html| check_rows(html) }
    end

    it "reads certifications in as many queries for many users as for few, on the page" do
      few = certification_reads { get staff_dashboard_index_path }.size
      2.times { add_signed_in_user_with_certifications }

      expect(certification_reads { get staff_dashboard_index_path }.size).to eq(few)
    end

    it "reads certifications in as many queries for many users as for few, in the refresh_tables JSON" do
      few = certification_reads { get "/staff_dashboard/refresh_tables" }.size
      2.times { add_signed_in_user_with_certifications }

      expect(certification_reads { get "/staff_dashboard/refresh_tables" }.size).to eq(few)
    end

    it "reads certifications in as many queries for many users as for few, in the live table broadcast" do
      few = certification_reads { StaffDashboardChannel.broadcast_table_updates(space.id) }.size
      2.times { add_signed_in_user_with_certifications }

      expect(certification_reads { StaffDashboardChannel.broadcast_table_updates(space.id) }.size).to eq(few)
    end
  end

  context "in a space with its own trainings" do
    let!(:space) { create(:space, name: "MTC") }

    def check_rows(html)
      [visitor, neighbour].each do |user|
        expect(cert_names(html, user)).to contain_exactly("Laser Cutting Here", "Soldering Here And There")
      end
      expect(cert_names(html, stranger)).to be_empty
    end

    it_behaves_like "the signed-in rows of every response"
  end

  context "in the CEED space" do
    let!(:space) { create(:space, name: "CEED") }

    def check_rows(html)
      [visitor, neighbour].each do |user|
        expect(cert_names(html, user)).to contain_exactly("Laser Cutting Here", "Soldering Here And There", "Welding Only There")
      end
      expect(cert_names(html, stranger)).to contain_exactly("Welding Only There")
    end

    it_behaves_like "the signed-in rows of every response"

    # A certification earned through a proficient project has no training session.
    describe "a certification earned through a proficient project" do
      let(:project) { create(:proficient_project, training: there_training) }

      before do
        sign_in_as(:staff, space: space)
        sign_in_session(visitor, space)
        certification = create(:certification, user: visitor, training_session: nil, training: nil)
        create(:proficient_project_session, user: create(:user, :admin), certification: certification, proficient_project: project)
      end

      it "is listed on the page, in the refresh_tables JSON and in the live table broadcast" do
        get staff_dashboard_index_path
        expect(cert_names(response.body, visitor)).to eq(["Welding Only There"])
        get "/staff_dashboard/refresh_tables"
        expect(cert_names(json["signed_in"], visitor)).to eq(["Welding Only There"])
        expect { StaffDashboardChannel.broadcast_table_updates(space.id) }
          .to have_broadcasted_to(StaffDashboardChannel.table_stream(space.id, :en)).from_channel(Turbo::StreamsChannel)
          .with { |html| expect(cert_names(html, visitor)).to eq(["Welding Only There"]) }
      end
    end
  end
end
