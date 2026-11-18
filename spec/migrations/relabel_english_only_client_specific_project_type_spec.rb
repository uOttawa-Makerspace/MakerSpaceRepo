# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261118110000_relabel_english_only_client_specific_project_type")

# PostgreSQL schema changes are transactional, so every example (the check, the archive schema and the record
# table) is rolled back. The test database is built from db/schema.rb, which already has the new check, so each
# example first puts the older check back, the one that allows 'Client Specific'.
module RelabelProjectTypeSpecHelpers
  def old_type = "Client Specific"
  def label = "Spécifique au client / Client Specific"

  def conn = ActiveRecord::Base.connection

  def put_old_check_back
    conn.execute("CREATE SCHEMA IF NOT EXISTS archive")
    conn.remove_check_constraint(:project_proposals, name: "project_proposals_project_type_check")
    conn.add_check_constraint(:project_proposals,
                              "project_type IN ('General', '#{label}', 'N/A | S/O', '#{old_type}')",
                              name: "project_proposals_project_type_check")
  end

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
  end

  # Writes the stored value directly, as older rows hold it.
  def set_type(proposal, type)
    conn.execute("UPDATE project_proposals SET project_type = #{conn.quote(type)} WHERE id = #{proposal.id.to_i}")
  end

  def proposal_with(type) = create(:project_proposal).tap { |proposal| set_type(proposal, type) }

  def write_type(proposal, type) = conn.transaction(requires_new: true) { set_type(proposal, type) }

  def stored = conn.select_rows("SELECT id, project_type, updated_at FROM project_proposals ORDER BY id")

  def record_exists? = conn.select_value("SELECT to_regclass('archive.project_proposal_project_types')::text").present?
end

RSpec.describe RelabelEnglishOnlyClientSpecificProjectType do
  include RelabelProjectTypeSpecHelpers

  before { put_old_check_back }

  let!(:old_ones) { [proposal_with(old_type), proposal_with(old_type)] }
  let!(:others) { [proposal_with("General"), proposal_with(label), proposal_with("N/A | S/O"), proposal_with(nil)] }
  let!(:before_up) { stored }

  describe "#up" do
    it "gives the English-only proposals the bilingual label and leaves every other row as it was" do
      migrate(:up)

      expected = before_up.map do |id, type, updated_at|
        [id, old_ones.map(&:id).include?(id) ? label : type, updated_at]
      end
      expect(stored).to eq(expected)
      expect(old_ones.map { |proposal| proposal.reload.project_type }).to eq([label, label])
    end

    it "records each relabeled proposal's id and old value" do
      migrate(:up)

      expect(conn.select_rows("SELECT project_proposal_id, project_type FROM archive.project_proposal_project_types " \
                              "ORDER BY 1")).to eq(old_ones.map { |proposal| [proposal.id, old_type] })
    end

    it "refuses the English-only text afterwards and still accepts the form's values and NULL" do
      migrate(:up)

      expect { write_type(others.first, old_type) }
        .to raise_error(ActiveRecord::CheckViolation, /project_proposals_project_type_check/)
      ["General", label, "N/A | S/O", nil].each do |type|
        expect { write_type(others.first, type) }.not_to raise_error
      end
    end

    it "stops, changing nothing, while a row holds another value outside the list" do
      proposal = others.first
      conn.remove_check_constraint(:project_proposals, name: "project_proposals_project_type_check")
      set_type(proposal, "S/O | N/A")
      before = stored

      expect { conn.transaction(requires_new: true) { migrate(:up) } }
        .to raise_error(ValueCheckGuard::ValuesOutsideList, %r{project_proposals.project_type: "S/O \| N/A" \(1\)})
      expect(stored).to eq(before)
      expect(record_exists?).to be(false)
    end
  end

  describe "#down" do
    it "puts every old value and the older check back, and drops the record table" do
      migrate(:up)

      migrate(:down)

      expect(stored).to eq(before_up)
      expect(record_exists?).to be(false)
      expect { write_type(others.first, old_type) }.not_to raise_error
    end

    it "stops, changing nothing, when a relabeled proposal was given another type since" do
      migrate(:up)
      set_type(old_ones.first, "General")
      before = stored

      expect { migrate(:down) }.to raise_error(/1 relabeled project proposal\(s\) hold another project type since/)
      expect(stored).to eq(before)
      expect(record_exists?).to be(true)
    end
  end
end

# The proposal page and the edit form of an English-only proposal, before and after the relabel: it shows the
# label every client-specific proposal shows, and its edit form now checks that type.
RSpec.describe RelabelEnglishOnlyClientSpecificProjectType, "on a proposal's pages", type: :request do
  include RelabelProjectTypeSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let(:proposal) { create(:project_proposal, user: owner) }

  before do
    put_old_check_back
    set_type(proposal, old_type)
    session_login!(owner)
  end

  def checked_types
    get edit_project_proposal_path(proposal)
    Nokogiri::HTML(response.body).css("input[name='project_proposal[project_type]'][checked]").map { |i| i["value"] }
  end

  it "shows the bilingual label and checks it on the edit form" do
    get project_proposal_path(proposal)
    expect(response.body).to include("Project Type:</b> #{old_type}</li>")
    expect(checked_types).to be_empty

    migrate(:up)

    get project_proposal_path(proposal)
    expect(response.body).to include("Project Type:</b> #{label}</li>")
    expect(checked_types).to eq([label])
  end
end
