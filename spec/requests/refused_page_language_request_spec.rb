# frozen_string_literal: true

require "rails_helper"

# A form refused by create or update is drawn at the address the form was sent to, which answers no visit. The
# language switch of that page comes back to the form's own page instead.
RSpec.describe "Language switch on a refused form", type: :request do
  let(:job_type) { create(:job_type, name: "Mill") }

  before do
    create(:job_type, name: "Laser")
    log_in!(create(:user, :admin))
  end

  def return_to
    Nokogiri::HTML(response.body).css("input[name='return_to']").pluck("value").uniq
  end

  def switch_to_french
    patch locale_path, params: { locale: "fr", return_to: return_to.first }
    follow_redirect!
  end

  it "returns to the new form after a refused create" do
    post admin_job_types_path, params: { job_type: { name: "Laser" } }

    expect(return_to).to eq([new_admin_job_type_path])
    switch_to_french
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Nouveau type de commande")
  end

  it "returns to the edit form after a refused update" do
    patch admin_job_type_path(job_type), params: { job_type: { name: "Laser" } }

    expect(return_to).to eq([edit_admin_job_type_path(job_type)])
    switch_to_french
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Modification du type de commande")
  end

  it "still returns to the new form after a second refusal" do
    2.times do
      post admin_job_types_path, params: { job_type: { name: "Laser" } },
        headers: { "HTTP_REFERER" => "http://www.example.com#{admin_job_types_path}" }
    end

    expect(return_to).to eq([new_admin_job_type_path])
  end

  it "returns to the new form of a refused training" do
    post admin_trainings_path, params: { training: { name_en: "" } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(return_to).to eq([new_admin_training_path])
  end

  it "keeps the path and query of a visited page" do
    get new_admin_job_type_path(from: "settings", locale: "en")

    expect(return_to).to eq(["#{new_admin_job_type_path}?from=settings"])
  end

  def pinned_address
    Nokogiri::HTML(response.body).at_css("#add-new-quick-access")["data-path"]
  end

  it "names the form's page on the quick access pin of a refused form" do
    post admin_job_types_path, params: { job_type: { name: "Laser" } }

    expect(pinned_address).to eq(new_admin_job_type_path)
  end

  it "leaves the quick access pin of a visited page to read the address bar" do
    get new_admin_job_type_path

    expect(pinned_address).to be_nil
  end

  it "leaves a failed sign-in at the address it was drawn at" do
    delete logout_path
    post login_authentication_path, params: { username_email: "nobody@example.com", password: "wrong" }

    expect(return_to).to eq([login_authentication_path])
  end
end
