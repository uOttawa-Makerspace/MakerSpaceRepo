# frozen_string_literal: true

require "rails_helper"

# Pages that show or hide parts by the signed-in user's role: the Development Program header's
# badges menu and the certifications tab of a profile. They read the role through User's
# predicates, so a previewed role (RolePreview) answers for them too.
RSpec.describe "Role reads in pages", type: :request do
  include ContentSpecHelpers

  describe "the Development Program header's badges menu" do
    # A regular user gets a plain link to their badges; every other role, also a user with the
    # volunteer role or none, gets the badges dropdown.
    dropdown_by_role = { "regular_user" => false, "volunteer" => true, nil => true, "staff" => true, "admin" => true }
    dropdown_by_role.each do |role, dropdown|
      it "#{dropdown ? 'shows the dropdown' : 'shows the plain link'} for the role #{role.inspect}" do
        content_login!(create(:user, :regular_user, role: role))

        get all_badges_development_programs_path

        expect(response).to have_http_status(:ok)
        page = Nokogiri::HTML(response.body)
        expect(page.at_css("#dropdown-badges").present?).to be(dropdown)
        expect(page.at_css("a.nav-link[href='#{all_badges_development_programs_path}']").present?).to be(!dropdown)
      end
    end
  end

  describe "the certifications tab of a profile" do
    let(:learner) { create(:user, :regular_user) }
    let(:trainer) { create(:user, :staff) }

    before do
      session = create(:training_session, training: create(:training), level: "Beginner", user: trainer)
      Certification.create!(user: learner, training_session: session, level: "Beginner")
    end

    def demote_buttons
      Nokogiri::HTML(response.body).css("a.demote-button").size
    end

    it "offers the staff member who trained the learner no demote button, which only admins can use" do
      content_login!(trainer)
      get user_path(learner.username)

      expect(response).to have_http_status(:ok)
      expect(demote_buttons).to eq(0)
      get open_modal_admin_certifications_path(id: Certification.find_by!(user: learner).id), xhr: true
      expect(response).to have_http_status(:forbidden)
    end

    it "does not let another staff member demote it" do
      content_login!(create(:user, :staff))
      get user_path(learner.username)

      expect(response).to have_http_status(:ok)
      expect(demote_buttons).to eq(0)
    end

    it "lets an admin demote it" do
      content_login!(create(:user, :admin))
      get user_path(learner.username)

      expect(demote_buttons).to eq(1)
    end
  end
end
