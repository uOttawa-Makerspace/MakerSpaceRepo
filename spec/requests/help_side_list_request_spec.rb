# frozen_string_literal: true

require "rails_helper"

# The getting started and licence layouts list their pages in a side list that
# marks the page being shown.
RSpec.describe "Help pages side list", type: :request do
  def side_links(path, locale = "en")
    get path, params: {locale: locale}
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).css("nav.help-side-panel ul a")
  end

  def current_hrefs(links) = links.select { |a| a["aria-current"] == "page" }.map { |a| a["href"] }

  getting_started = %i[getting_started_sua_path getting_started_cr_path]
  licences = %i[licenses_cca_path licenses_ccasa_path licenses_ccand_path
                licenses_ccanc_path licenses_ancsa_path licenses_ancnd_path]

  { "getting started" => getting_started, "licence" => licences }.each do |name, helpers|
    it "lists every #{name} page and marks only the one shown, in English and French" do
      paths = helpers.map { |h| send(h) }
      %w[en fr].each do |locale|
        paths.each do |path|
          links = side_links(path, locale)
          expect(links.map { |a| a["href"] }).to eq(paths)
          expect(current_hrefs(links)).to eq([path])
        end
      end
    end
  end

  it "names the side list after its title" do
    get licenses_cca_path
    nav = Nokogiri::HTML(response.body).at_css("nav.help-side-panel")
    expect(nav["aria-labelledby"]).to be_present
    expect(Nokogiri::HTML(response.body).at_css("##{nav['aria-labelledby']}").text.squish).to eq("Licenses")
  end
end
