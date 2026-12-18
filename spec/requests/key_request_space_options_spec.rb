require "rails_helper"

# The department dropdown on the first key request form (new request and wizard step 1).
RSpec.describe "Key request department options", type: :request do
  let!(:staff) { sign_in_as(:staff) }
  let!(:charlie) { create(:space, name: "Charlie Lab") }
  let!(:alpha) { create(:space, name: "Alpha Lab") }
  let!(:bravo) { create(:space, name: "Bravo Lab") }

  def space_select
    Nokogiri::HTML(response.body).at_css("select#space-select")
  end

  def option_pairs
    space_select.css("option").map { |o| [o.text, o["value"]] }
  end

  def space_pairs
    option_pairs.reject { |_, value| value.empty? }
  end

  shared_examples "a department dropdown" do
    it "lists every space with its id as the value" do
      expect(response).to have_http_status(:ok)
      expect(space_select["name"]).to eq("key_request[space_id]")
      expect(space_pairs).to match_array(Space.pluck(:name, :id).map { |name, id| [name, id.to_s] })
      expect(space_pairs).to include(
        ["Alpha Lab", alpha.id.to_s], ["Bravo Lab", bravo.id.to_s], ["Charlie Lab", charlie.id.to_s]
      )
    end

    it "sorts spaces by name" do
      expect(space_pairs.map(&:first)).to eq(Space.pluck(:name).sort)
    end
  end

  describe "GET new" do
    before { get new_key_request_path }

    it_behaves_like "a department dropdown"

    it "offers the prompt first and selects nothing" do
      expect(option_pairs.first).to eq(["Choose Space...", ""])
      expect(space_select.css("option[selected]")).to be_empty
    end
  end

  describe "wizard step 1" do
    let!(:key_request) { create(:key_request, :status_in_progress, user: staff, space: bravo) }

    before { get key_request_steps_path(key_request_id: key_request.id, step: 1) }

    it_behaves_like "a department dropdown"

    it "drops the prompt and selects the space already chosen" do
      expect(option_pairs.map(&:first)).not_to include("Choose Space...")
      expect(space_select.css("option[selected]").map { |o| o["value"] }).to eq([bravo.id.to_s])
    end
  end
end
