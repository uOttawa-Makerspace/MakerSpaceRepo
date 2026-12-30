# frozen_string_literal: true

require "rails_helper"

# Sections that a radio button shows or hides (data-show and data-hide, app/javascript/src/forms.ts), on the four
# pages that use them: when the page opens and after each pick.
RSpec.describe "Sections shown by radio buttons", type: :system, skip_bullet: true do
  describe "Student details in the profile settings" do
    def open_settings(identity)
      traits = identity.end_with?("grad") ? [ :student ] : []
      user = create(:user, *traits, identity: identity)
      log_in_as(user, to: settings_profile_path)
      wait_for_app_js
    end

    def pick(identity)
      find("#user_identity_#{identity}").click
    end

    def expect_student_details(shown)
      expect(page).to have_css("#students-only", visible: shown ? :visible : :hidden)
    end

    %w[faculty_member staff_member community_member].each do |identity|
      it "is hidden when the page of a #{identity} opens" do
        open_settings(identity)
        expect_student_details(false)
      end
    end

    %w[undergrad grad international_undergrad international_grad].each do |identity|
      it "is shown when the page of a #{identity} opens" do
        open_settings(identity)
        expect_student_details(true)
      end
    end

    it "is shown when the page of someone with no identity opens" do
      user = create(:user)
      user.update_columns(identity: "unknown")
      log_in_as(user, to: settings_profile_path)
      wait_for_app_js
      expect_student_details(true)
    end

    it "follows each pick" do
      open_settings("undergrad")
      { "faculty_member" => false, "grad" => true, "staff_member" => false, "international_grad" => true,
        "community_member" => false, "undergrad" => true }.each do |identity, shown|
        pick(identity)
        expect_student_details(shown)
      end
    end
  end

  describe "Student details on the sign up page" do
    before do
      visit new_user_path
      wait_for_app_js
    end

    it "is hidden when the page opens, and follows each pick" do
      expect(page).to have_css("#students-only", visible: :hidden)
      picks = { "faculty_member" => false, "grad" => true, "community_member" => false, "undergrad" => true }
      picks.each do |identity, shown|
        find("#user_identity_#{identity}").click
        expect(page).to have_css("#students-only", visible: shown ? :visible : :hidden)
      end
    end
  end

  describe "the walk-in safety sheet" do
    before do
      log_in_as(create(:user), to: walk_in_safety_sheets_path)
      wait_for_app_js
    end

    def expect_contacts(adult:)
      expect(page).to have_css("#adult-contact", visible: adult ? :visible : :hidden)
      expect(page).to have_css("#minor-contact", visible: adult ? :hidden : :visible)
      expect(page).to have_css("#adult-contact > fieldset#{adult ? ':not([disabled])' : '[disabled]'}", visible: :all)
      expect(page).to have_css("#minor-contact > fieldset#{adult ? '[disabled]' : ':not([disabled])'}", visible: :all)
    end

    it "opens on the adult contacts and follows each pick" do
      expect_contacts(adult: true)
      find("label[for='walk_in_safety_sheet_is_minor_true']").click
      expect_contacts(adult: false)
      find("label[for='walk_in_safety_sheet_is_minor_false']").click
      expect_contacts(adult: true)
    end
  end

  describe "the CSV dumps of the admin area" do
    before do
      log_in_as(create(:user, :admin), to: admin_cdel_reports_index_path)
      wait_for_app_js
    end

    # The fieldset in use is shown and enabled, the other one hidden and disabled.
    def expect_range(chosen)
      used, unused = chosen ? %w[#dateRange #dateSemester] : %w[#dateSemester #dateRange]
      expect(page).to have_css("#{used}:not([disabled])", visible: :visible)
      expect(page).to have_css("#{unused}[disabled]", visible: :hidden)
    end

    it "opens on the date range and follows each pick" do
      expect_range(true)
      find("#date_format_semester").click
      expect_range(false)
      find("#date_format_range").click
      expect_range(true)
    end
  end
end
