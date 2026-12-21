require "rails_helper"

# The supervisor dropdown on the first key request form (new request and wizard step 1).
RSpec.describe "Key request supervisor options", type: :request do
  let!(:staff) { sign_in_as(:staff) }
  let!(:space) { create(:space) }
  let!(:bea) { create(:user, :admin, name: "Bea Admin") }
  let!(:aaron) { create(:user, :admin, name: "aaron admin") }
  let!(:cara) { create(:user, :admin, name: "Cara Admin") }
  let!(:not_an_admin) { create(:user, :staff, name: "Aaa Staff") }

  def supervisor_select
    Nokogiri::HTML(response.body).at_css("select#supervisor-select")
  end

  def option_pairs
    supervisor_select.css("option").map { |o| [o.text, o["value"]] }
  end

  def admin_pairs
    option_pairs.reject { |_, value| value.empty? }
  end

  shared_examples "a supervisor dropdown" do
    it "starts with the prompt and lists only admins, with their ids as values" do
      expect(response).to have_http_status(:ok)
      expect(supervisor_select["name"]).to eq("key_request[supervisor_id]")
      expect(admin_pairs).to match_array(
        [[bea.name, bea.id.to_s], [aaron.name, aaron.id.to_s], [cara.name, cara.id.to_s]]
      )
      expect(response.body).not_to include("Aaa Staff")
    end

    it "sorts admins by name, ignoring case" do
      expect(admin_pairs.map(&:first)).to eq(["aaron admin", "Bea Admin", "Cara Admin"])
    end
  end

  describe "GET new" do
    before { get new_key_request_path }

    it_behaves_like "a supervisor dropdown"

    it "offers the prompt first" do
      expect(option_pairs.first).to eq(["Choose Supervisor...", ""])
    end

    it "selects nothing" do
      expect(supervisor_select.css("option[selected]")).to be_empty
    end
  end

  describe "wizard step 1" do
    let!(:key_request) do
      create(:key_request, :status_in_progress, user: staff, supervisor: cara, space: space)
    end

    before { get key_request_steps_path(key_request_id: key_request.id, step: 1) }

    it_behaves_like "a supervisor dropdown"

    it "drops the prompt and selects the supervisor already chosen" do
      expect(option_pairs.map(&:first)).not_to include("Choose Supervisor...")
      selected = supervisor_select.css("option[selected]")
      expect(selected.map { |o| o["value"] }).to eq([cara.id.to_s])
    end
  end
end
