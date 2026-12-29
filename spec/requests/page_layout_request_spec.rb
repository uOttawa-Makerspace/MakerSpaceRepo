# frozen_string_literal: true

require "rails_helper"

# What the application layout draws around a page: the full width or the centred container, and the volunteer or
# development program header of those areas. Controllers ask for them through ApplicationHelper before actions.
RSpec.describe "Page layout", type: :request do
  def page
    Nokogiri::HTML(response.body)
  end

  def main_classes
    page.at_css("main#main-content")["class"].split
  end

  def area_header_linking_to(path)
    page.css(%(nav.navbar-staff a.navbar-brand[href="#{path}"]))
  end

  describe "page width", mutant_expression: "ApplicationHelper#no_container" do
    it "draws the volunteer program page full width" do
      get volunteers_path
      expect(response).to have_http_status(:ok)
      expect(main_classes).not_to include("container-lg")
    end

    it "draws a page that does not ask for the full width in the container" do
      vol_sign_in_as(:volunteer)
      get my_stats_volunteers_path
      expect(response).to have_http_status(:ok)
      expect(main_classes).to include("container-lg")
    end
  end

  describe "volunteer header", mutant_expression: "ApplicationHelper#with_volunteer_header" do
    it "draws the volunteer program header on a volunteer area page" do
      vol_sign_in_as(:volunteer)
      get my_stats_volunteers_path
      expect(response).to have_http_status(:ok)
      expect(area_header_linking_to(volunteers_path)).to be_present
    end

    it "leaves it off a page of another area" do
      vol_sign_in_as(:volunteer)
      get skills_development_programs_path
      expect(response).to have_http_status(:ok)
      expect(area_header_linking_to(volunteers_path)).to be_empty
    end
  end

  describe "volunteer header menu" do
    def bar
      page.css("nav.navbar-staff").find { |nav| nav.at_css(%(a.navbar-brand[href="#{volunteers_path}"])) }
    end

    it "has no menu toggler for a guest or a member outside the program, who have no links in it" do
      get volunteers_path
      expect(bar).to be_present
      expect(bar.css(".navbar-toggler, .navbar-collapse")).to be_empty

      vol_sign_in_as(:regular)
      get volunteers_path
      expect(bar).to be_present
      expect(bar.css(".navbar-toggler, .navbar-collapse")).to be_empty
    end

    it "has a toggler for the menu of a volunteer and of a staff member" do
      %i[volunteer staff].each do |role|
        vol_sign_in_as(role)
        get volunteers_path
        toggler = bar.at_css(".navbar-toggler")
        expect(toggler["data-bs-target"]).to eq("#volunteerNavbarContent")
        expect(bar.css("#volunteerNavbarContent a.nav-link")).to be_present
      end
    end
  end

  describe "MakerRoom header menu" do
    def menu_controls = page.css('.navbar-toggler[data-bs-target="#navbarSubSpaceBooking"], #navbarSubSpaceBooking')

    it "has no menu toggler while there is no room to list, and one once there is" do
      vol_sign_in_as(:staff)
      get sub_space_booking_index_path
      expect(area_header_linking_to(sub_space_booking_index_path)).to be_present
      expect(menu_controls).to be_empty

      create(:sub_space, name: "Quiet Room")
      get sub_space_booking_index_path
      expect(menu_controls.size).to eq(2)
      expect(page.at_css("#navbarSubSpaceBooking").text).to include("Quiet Room")
    end
  end

  describe "development program header", mutant_expression: "ApplicationHelper#with_development_header" do
    it "draws the development program header on a development program page" do
      vol_sign_in_as(:regular)
      get skills_development_programs_path
      expect(response).to have_http_status(:ok)
      expect(area_header_linking_to(development_programs_path)).to be_present
    end

    it "leaves it off a page of another area" do
      vol_sign_in_as(:volunteer)
      get my_stats_volunteers_path
      expect(response).to have_http_status(:ok)
      expect(area_header_linking_to(development_programs_path)).to be_empty
    end
  end
end
