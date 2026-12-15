# frozen_string_literal: true

require "rails_helper"

# Page flows that depend on a picker built by a Stimulus controller: the print
# failed form of the printer usage log, the program picker of the sign-up form
# and the space filter of the volunteer task index.
RSpec.describe "Picker page flows", type: :system, skip_bullet: true do
  def picker_value(id)
    page.evaluate_script("document.getElementById(#{id.to_json}).tomselect.getValue()")
  end

  describe "print failed form" do
    let(:admin) { create(:user, :admin) }
    let!(:last_session) { create(:printer_session, :um2p_session, in_use: true) }

    before do
      log_in_as(admin, to: staff_printers_updates_printers_path)
      expect(page).to have_css("#printerNumberSelect.tomselected", visible: :all)
      expect(page).to have_css("#print_failed_message_username.tomselected", visible: :all)
    end

    it "is filled with the user and printer of the Notify failed button" do
      click_button "Notify failed"
      expect(page).to have_css("#printFailedModal.show")
      expect(picker_value("print_failed_message_username")).to eq(last_session.user.username)
      expect(picker_value("printerNumberSelect")).to eq(last_session.printer.id.to_s)
    end

    it "fills in the printer's last user when its last session is no longer in use" do
      last_session.update!(in_use: false)
      visit staff_printers_updates_printers_path
      expect(page).to have_css("#print_failed_message_username.tomselected", visible: :all)
      click_button "Notify failed"
      expect(page).to have_css("#printFailedModal.show")
      expect(picker_value("printerNumberSelect")).to eq(last_session.printer.id.to_s)
      expect(picker_value("print_failed_message_username")).to eq(last_session.user.username)
    end

    it "lets staff replace the filled user by searching for another" do
      create(:user, :regular_user, username: "zeldaqx")
      click_button "Notify failed"
      expect(page).to have_css("#printFailedModal.show")
      expect(picker_value("print_failed_message_username")).to eq(last_session.user.username)
      wrapper = find("#print_failed_message_username + .ts-wrapper")
      wrapper.find(".ts-control").click
      wrapper.find(".ts-control input").send_keys("zeldaq")
      wrapper.find(".ts-dropdown .option", text: "zeldaqx").click
      page.document.synchronize do
        raise Capybara::ExpectationNotMet, "not replaced" unless picker_value("print_failed_message_username") == "zeldaqx"
      end
    end

    it "fills in the last user of the printer picked while no user is picked" do
      page.document.synchronize do
        page.execute_script("document.getElementById('printerNumberSelect').tomselect.setValue(arguments[0])", last_session.printer.id.to_s)
        raise Capybara::ExpectationNotMet, "no user" unless picker_value("print_failed_message_username") == last_session.user.username
      end
    end
  end

  it "offers on the sign-up form only the programs of the chosen faculty" do
    create(:uni_program, program: "Civil Engineering", faculty: "Engineering")
    create(:uni_program, program: "Physics", faculty: "Science")
    visit new_user_path
    expect(page).to have_css("#user_program.tomselected", visible: :all)
    # The student fieldset shows once the visitor says they are a student.
    page.execute_script(<<~JS)
      const faculty = document.getElementById("user_faculty");
      faculty.value = "Science";
      faculty.dispatchEvent(new Event("change", { bubbles: true }));
    JS
    programs = -> { page.evaluate_script("Object.keys(document.getElementById('user_program').tomselect.options)") }
    page.document.synchronize do
      raise Capybara::ExpectationNotMet, "not narrowed" if programs.call.include?("Civil Engineering")
    end
    expect(programs.call).to include("Physics")
  end

  it "shows on the volunteer task index only the tasks of the space picked" do
    shop = create(:space, name: "Shop")
    studio = create(:space, name: "Studio")
    create(:volunteer_task, title: "Sweep the shop floor", space: shop)
    create(:volunteer_task, title: "Paint the mural", space: studio)
    log_in_as(create(:user, :volunteer_with_volunteer_program), to: volunteer_tasks_path)
    expect(page).to have_css("#spaceFilter.tomselected", visible: :all)
    page.execute_script("document.getElementById('spaceFilter').tomselect.setValue('studio')")
    expect(page).to have_css(".task-item-card-col", text: "Paint the mural")
    expect(page).to have_no_css(".task-item-card-col", text: "Sweep the shop floor")
  end
end
