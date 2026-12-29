# frozen_string_literal: true

require "rails_helper"

# Characterization of Admin::SpacesController (chunk 14).
# AdminAreaController#ensure_admin sends a guest to the login page and every
# other non-admin to "/" with no flash. Redirects use redirect_back, so without
# a Referer they land on root_path.

RSpec.describe "Admin spaces", type: :request, mutant_expression: "Admin::SpacesController*" do
  include SpacesSpecHelpers

  before { seed_booking_statuses! }

  let!(:space) { create(:space, name: "Alpha") }
  let!(:room) { create(:sub_space, space: space, name: "Room A") }

  def snapshot
    [Space.count, SubSpace.count, space.reload.attributes, room.reload.attributes,
     SpaceManagerJoin.count, StaffNeededCalendar.count, SubSpaceBooking.count]
  end

  describe "role matrix" do
    let(:calls) do
      {
        index: -> { get admin_spaces_path },
        edit: -> { get edit_admin_space_path(space) },
        create: -> { post admin_spaces_path, params: { space_params: { name: "Nope" } } },
        create_sub_space: -> { put admin_space_create_sub_space_path(space_id: space.id), params: { name: "Nope" } },
        delete_sub_space: -> { delete admin_space_delete_sub_space_path(space_id: space.id, id: room.id) },
        approval: -> { put admin_space_change_sub_space_approval_path(space_id: space.id, id: room.id) },
        default_public: -> { post admin_space_change_sub_space_default_public_path(space_id: space.id, id: room.id) },
        rename_sub: -> { patch admin_space_update_sub_space_path(space_id: space.id, id: room.id), params: { name: "Nope" } },
        max_duration: -> { patch admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id), params: { max_hours: 3 } },
        max_auto: -> { patch admin_space_set_max_automatic_approval_hour_path(space_id: space.id, sub_space_id: room.id), params: { auto_approve_hours: 3 } },
        update_name: -> { post admin_space_update_name_path(space_id: space.id), params: { name: "Nope" } },
        capacity: -> { post update_max_capacity_admin_spaces_path, params: { space_id: space.id, max_capacity: 9 } },
        keycode: -> { patch update_keycode_admin_spaces_path, params: { space_id: space.id, keycode: "Nope" } },
        add_manager: -> { patch add_space_manager_admin_spaces_path, params: { space_id: space.id, space_manager_id: create(:user, :admin).id } },
        remove_manager: -> { patch remove_space_manager_admin_spaces_path, params: { space_manager_join_id: 0 } },
        destroy: -> { delete admin_space_destroy_path(space_id: space.id), params: { id: space.id, admin_input: "ALPHA" } },
        calendars: -> { put update_staff_needed_calendars_admin_spaces_path, params: { space_id: space.id, staff_needed_calendar: ["https://x.test/a.ics"] } }
      }
    end

    %i[guest regular staff].each do |role|
      it "bounces #{role} on every action and changes nothing" do
        sign_in_as(role)
        calls.each do |name, call|
          before_state = snapshot
          instance_exec(&call)
          expect_admin_area_bounce(guest: role == :guest)
          expect(snapshot).to eq(before_state), name.to_s
        end
      end
    end
  end

  context "as admin" do
    let!(:admin) { sign_in_as(:admin) }

    it "lists spaces (index) and renders the edit page" do
      get admin_spaces_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Alpha")
      get edit_admin_space_path(space)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Room A")
    end

    it "counts each training's sessions and active certifications, across spaces, without a query per session",
       mutant_expression: %w[Admin::SpacesController#count_training_records Admin::SpacesController*] do
      laser = create(:training, name_en: "Laser", spaces: [space])
      create(:training, name_en: "Mill", spaces: [space])
      sessions = [space, space, create(:space)].map { |where| create(:training_session, training: laser, space: where) }
      sessions.each_with_index { |ts, i| create_list(:certification, 2 - (i / 2), training_session: ts, training: laser) }
      sessions.first.certifications.first.update_columns(active: false)

      get edit_admin_space_path(space)

      expect(response).to have_http_status(:ok)
      rows = Nokogiri::HTML(response.body).css("table tr").map { |tr| tr.css("td").map { |td| td.text.strip } }
      expect(rows).to include(["Laser", "3", "4", ""], ["Mill", "0", "0", ""])
    end

    it "gives every calendar colour input its own id and an accessible name, keeping each saved colour" do
      StaffNeededCalendar.create!(space: space, calendar_url: "https://x.test/a.ics", color: "#112233")
      StaffNeededCalendar.create!(space: space, calendar_url: "https://x.test/b.ics", color: "#445566")

      get edit_admin_space_path(space)

      page = Nokogiri::HTML(response.body)
      inputs = page.css("#link-container input[type=color]")
      expect(inputs.map { |input| input["value"] }).to match_array(%w[#112233 #445566])
      expect(inputs.map { |input| input["id"] }.uniq.size).to eq(2)
      expect(page.css("input[type=color][id]").map { |input| input["id"] }).to all(start_with("staff_needed_calendar_color_"))
      expect(page.css("#colorpicker")).to be_empty
      expect(page.css("input[type=color]").map { |input| input["aria-label"] }).to all(be_present)
    end

    it "gives every calendar name, url and role input its own id and an accessible name, keeping the submitted names" do
      StaffNeededCalendar.create!(space: space, name: "A", calendar_url: "https://x.test/a.ics", color: "#112233")
      StaffNeededCalendar.create!(space: space, name: "B", calendar_url: "https://x.test/b.ics", color: "#445566")

      get edit_admin_space_path(space)

      page = Nokogiri::HTML(response.body)
      { "staff_needed_calendar_name[]" => "input", "staff_needed_calendar[]" => "input", "staff_needed_calendar_role[]" => "select" }.each do |name, tag|
        saved = page.css("#link-container #{tag}[name='#{name}']")
        expect(saved.map { |field| field["id"] }.uniq.size).to eq(2)
        expect(page.css("#{tag}[name='#{name}']").map { |field| field["aria-label"] }).to all(be_present)
        expect(page.css("#new-link-input #{tag}[name='#{name}']").map { |field| field["id"] }).to eq([nil])
      end
      ids = page.css("#link-container [id]").map { |node| node["id"] }
      expect(ids).to eq(ids.uniq)
    end

    it "gives every element on the page a unique id, with two sub spaces" do
      create(:sub_space, space: space, name: "Room B")

      get edit_admin_space_path(space)

      page = Nokogiri::HTML(response.body)
      ids = page.css("[id]").map { |node| node["id"] }
      expect(ids.tally.select { |_id, count| count > 1 }).to be_empty
      expect(page.css("input[type=hidden][name=space_id]").size).to be >= 5
      expect(page.css("input[name=name]").map { |input| input["aria-label"] }).to all(be_present)
    end

    it "gives the new calendar row a colour the colour input accepts" do
      get edit_admin_space_path(space)

      colour = Nokogiri::HTML(response.body).at_css("#new-link-input input[type=color]")["value"]
      expect(colour).to match(/\A#\h{6}\z/)
    end

    it "edit 404s for an unknown space" do
      get edit_admin_space_path(0)
      expect(response).to have_http_status(:not_found)
    end

    describe "edit page contents", mutant_expression: "Admin::SpacesController#edit" do
      let!(:other_space) { create(:space, name: "Bravo") }

      it "shows only this space's calendars and sub spaces" do
        StaffNeededCalendar.create!(space: space, name: "Mine", calendar_url: "https://x.test/mine.ics",
                                    color: "#112233")
        StaffNeededCalendar.create!(space: other_space, name: "Theirs", calendar_url: "https://x.test/theirs.ics",
                                    color: "#445566")
        create(:sub_space, space: other_space, name: "Room Elsewhere")

        get edit_admin_space_path(space)

        page = Nokogiri::HTML(response.body)
        calendar_values = lambda do |field|
          page.css("#link-container input[name='#{field}']").map { |input| input["value"] }
        end
        expect(calendar_values.call("staff_needed_calendar[]")).to eq(["https://x.test/mine.ics"])
        expect(calendar_values.call("staff_needed_calendar_name[]")).to eq(["Mine"])
        expect(page.css("input[id^=sub_space_name_]").map { |input| input["value"] }).to eq(["Room A"])
        expect(response.body).not_to include("Room Elsewhere")
      end

      it "lists this space's sub spaces ordered by name" do
        create(:sub_space, space: space, name: "Room C")
        create(:sub_space, space: space, name: "Room B")

        get edit_admin_space_path(space)

        names = Nokogiri::HTML(response.body).css("input[id^=sub_space_name_]").map { |input| input["value"] }
        expect(names).to eq(["Room A", "Room B", "Room C"])
      end

      it "offers the skills by name, each with its own value, in the new training form" do
        zulu = create(:skill, name: "Zulu skill")
        alpha = create(:skill, name: "Alpha skill")

        get edit_admin_space_path(space)

        form = Nokogiri::HTML(response.body).at_css("form[action='/admin/trainings']")
        options = form.css("select[name='training[skill_id]'] option")
        offered = options.map { |option| [option.text, option["value"].to_i] }
        mine = offered.select { |name, _id| name.end_with?("skill") }
        expect(mine).to eq([["Alpha skill", alpha.id], ["Zulu skill", zulu.id]])
      end

      it "offers an empty new training form for this space" do
        get edit_admin_space_path(space)

        form = Nokogiri::HTML(response.body).at_css("form[action='/admin/trainings']")
        expect(form.at_css("input[name='training[name_en]']")["value"]).to be_nil
        expect(form.at_css("input[name='training[name_fr]']")["value"]).to be_nil
        expect(form.at_css("input[name='training[space_ids][]']")["value"]).to eq(space.id.to_s)
      end

      it "offers a select-an-admin prompt first, then only the admins by name ignoring case" do
        admin.update!(name: "Zed Admin")
        lower = create(:user, :admin, name: "bravo admin")
        upper = create(:user, :admin, name: "Alpha Admin")
        create(:user, :staff, name: "Aaron Staff")

        get edit_admin_space_path(space)

        options = Nokogiri::HTML(response.body).css("#space-manager-select option")
                          .map { |option| [option.text, option["value"].to_i] }
        expect(options).to eq([["Select an Admin", -1], ["Alpha Admin", upper.id], ["bravo admin", lower.id],
                               ["Zed Admin", admin.id]])
      end

      it "says what deleting a space needs and takes along, and that the second confirmation deletes it" do
        said = %w[en fr].map do |locale|
          get edit_admin_space_path(space, locale: locale)
          page = Nokogiri::HTML(response.body)
          button = page.at_css("input.btn-danger[name=commit]")
          [page.at_css("span.text-danger").text, button["data-confirmation-message-value"]]
        end

        expect(said.first).to all(include("the second confirmation deletes the space"))
        expect(said.first.first).to include("only when nothing is recorded for it any more", "deleted with it")
        expect(said.last).to all(include("la deuxième confirmation supprime l'espace"))
        expect(said.last.first).to include("que lorsque plus rien n'y est enregistré", "supprimés avec lui")
      end
    end

    describe "create", mutant_expression: "Admin::SpacesController#create" do
      it "creates a space and redirects back with a notice" do
        expect {
          post admin_spaces_path, params: { space_params: { name: "Beta", max_capacity: 7, keycode: "k1" } }
        }.to change(Space, :count).by(1)
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("Space created successfully!")
        expect(Space.find_by!(name: "Beta")).to have_attributes(max_capacity: 7, keycode: "k1")
      end

      it "creates the popular hour rows for the new space and none when the save fails" do
        expect {
          post admin_spaces_path, params: { space_params: { name: "Beta", max_capacity: 7, keycode: "k1" } }
        }.to change(PopularHour, :count).by(168)
        expect(Space.find_by!(name: "Beta").popular_hours.pluck(:day, :hour)).to match_array((0..6).to_a.product((0..23).to_a))

        expect { post admin_spaces_path, params: { space_params: { name: "Beta" } } }.not_to change(PopularHour, :count)
      end

      it "stores no space and shows the reason, not a server error, when the popular hour rows cannot be inserted" do
        allow(PopularHour).to receive(:insert_all).and_raise(ActiveRecord::StatementInvalid, "insert failed")
        expect {
          post admin_spaces_path, params: { space_params: { name: "Gamma", max_capacity: 7, keycode: "k9" } }
        }.not_to change { [Space.count, PopularHour.count] }
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to start_with("The space was not created. ").and include("popular hours")
        expect(Space.find_by(name: "Gamma")).to be_nil
      end

      it "alerts on a blank or duplicate name" do
        expect { post admin_spaces_path, params: { space_params: { name: "" } } }.not_to change(Space, :count)
        expect(flash[:alert]).to start_with("The space was not created. ")
        expect { post admin_spaces_path, params: { space_params: { name: "Alpha" } } }.not_to change(Space, :count)
        expect(flash[:alert]).to start_with("The space was not created. ")
      end

      it "redirects home with the ParameterMissing message when space_params is absent" do
        post admin_spaces_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to match(/space_params/)
      end
    end

    describe "sub spaces",
      mutant_expression: %w[
        Admin::SpacesController#create_sub_space
        Admin::SpacesController#delete_sub_space
        Admin::SpacesController#change_sub_space_default_public
        Admin::SpacesController#update_sub_space
        Admin::SpacesController#update_sub_space_limit
        Admin::SpacesController#set_max_booking_duration
        Admin::SpacesController#set_max_automatic_approval_hour
        Admin::SpacesController*
      ] do
      it "creates a sub space, with approval_required only when the param is '1'" do
        put admin_space_create_sub_space_path(space_id: space.id), params: { name: "Room B", approval_required: "1" }
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("Sub Space created!")
        expect(SubSpace.find_by!(name: "Room B")).to have_attributes(space_id: space.id, approval_required: true, default_public: false)

        put admin_space_create_sub_space_path(space_id: space.id), params: { name: "Room C", approval_required: "0" }
        expect(SubSpace.find_by!(name: "Room C").approval_required).to be(false)
      end

      it "says why and creates nothing when the sub space cannot be saved" do
        # Blank names are refused earlier, so the model's refusal is forced with an invalid record.
        allow(SubSpace).to receive(:new).and_return(SubSpace.new(space: space, name: nil))
        count = SubSpace.count
        put admin_space_create_sub_space_path(space_id: space.id), params: { name: "Room D", approval_required: "1" }
        expect(SubSpace.count).to eq(count)
        expect(flash[:notice]).to be_nil
        expect(flash[:alert]).to eq("The sub space was not created. A name is required for the space")
      end

      it "alerts when the name is blank and 404s for an unknown space" do
        expect {
          put admin_space_create_sub_space_path(space_id: space.id), params: { name: "" }
        }.not_to change(SubSpace, :count)
        expect(flash[:alert]).to eq("Please enter a name for the sub space")
        put admin_space_create_sub_space_path(space_id: 0), params: { name: "X" }
        expect(response).to have_http_status(:not_found)
      end

      it "renames, rejecting a blank name" do
        patch admin_space_update_sub_space_path(space_id: space.id, id: room.id), params: { name: "Room Z" }
        expect(response).to redirect_to(edit_admin_space_path(id: space.id, anchor: "sub_space_area"))
        expect(flash[:notice]).to eq("You've successfully renamed 'Room A' to 'Room Z'.")
        expect(room.reload.name).to eq("Room Z")

        patch admin_space_update_sub_space_path(space_id: space.id, id: room.id), params: { name: "" }
        expect(flash[:alert]).to eq("Sub Space name cannot be blank.")
        expect(room.reload.name).to eq("Room Z")
      end

      describe "approval toggle", mutant_expression: "Admin::SpacesController#change_sub_space_approval" do
        it "refuses to switch to automatic without space contact info" do
          create(:contact_info, space_id: create(:space).id)
          put admin_space_change_sub_space_approval_path(space_id: space.id, id: room.id)
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to eq("Please add contact information for the associated space disabling automatic booking.")
          expect(room.reload.approval_required).to be(false)
        end

        it "toggles both ways when contact info exists" do
          create(:contact_info, space_id: space.id)
          put admin_space_change_sub_space_approval_path(space_id: space.id, id: room.id)
          expect(response).to redirect_to(edit_admin_space_path(id: space.id, anchor: "sub_space_area"))
          expect(flash[:notice]).to eq("Aproval for Room A is now manual")
          expect(room.reload.approval_required).to be(true)
          put admin_space_change_sub_space_approval_path(space_id: space.id, id: room.id)
          expect(flash[:notice]).to eq("Aproval for Room A is now automatic")
          expect(room.reload.approval_required).to be(false)
        end
      end

      # default_public feeds SubSpaceBookingController#create (booking.public)
      # and the index "rules" text; both pinned in the bookings specs.
      it "toggles default_public (false by default) with a flash naming the new default" do
        expect(room.default_public).to be(false)
        post admin_space_change_sub_space_default_public_path(space_id: space.id, id: room.id)
        expect(response).to redirect_to(edit_admin_space_path(id: space.id, anchor: "sub_space_area"))
        expect(flash[:notice]).to eq("Bookings in Room A are public by default")
        expect(room.reload.default_public).to be(true)
        post admin_space_change_sub_space_default_public_path(space_id: space.id, id: room.id)
        expect(flash[:notice]).to eq("Bookings in Room A are private by default")
        expect(room.reload.default_public).to be(false)
      end

      it "sets and clears max booking duration / weekly hours / automatic approval hours (-1 clears)" do
        patch admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id), params: { max_hours: 4 }
        expect(response).to redirect_to(edit_admin_space_path(id: space.id, anchor: "sub_space_area"))
        expect(flash[:notice]).to eq("Max booking duration updated!")
        expect(room.reload.maximum_booking_duration).to eq(4)
        patch admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id), params: { max_hours: -1 }
        expect(room.reload.maximum_booking_duration).to be_nil

        patch admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id), params: { max_weekly_hours: 10 }
        expect(flash[:notice]).to eq("Max weekly booking duration updated!")
        expect(room.reload.maximum_booking_hours_per_week).to eq(10)
        patch admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id), params: { max_weekly_hours: -1 }
        expect(room.reload.maximum_booking_hours_per_week).to be_nil

        patch admin_space_set_max_automatic_approval_hour_path(space_id: space.id, sub_space_id: room.id), params: { auto_approve_hours: 2 }
        expect(flash[:notice]).to eq("Max automatic approval duration updated!")
        expect(room.reload.max_automatic_approval_hour).to eq(2)
        patch admin_space_set_max_automatic_approval_hour_path(space_id: space.id, sub_space_id: room.id), params: { auto_approve_hours: -1 }
        expect(room.reload.max_automatic_approval_hour).to be_nil
      end

      it "alerts when the limit params are missing" do
        patch admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id)
        expect(response).to redirect_to(edit_admin_space_path(id: space.id))
        expect(flash[:alert]).to eq("Choose a sub space and enter the number of hours for the limit you want to change.")
        patch admin_space_set_max_automatic_approval_hour_path(space_id: space.id, sub_space_id: room.id)
        expect(flash[:alert]).to eq("Choose a sub space and enter the number of hours for the automatic approval limit.")
      end

      it "refuses a limit that is not a whole number of hours and keeps the stored limits" do
        room.update!(maximum_booking_duration: 3, maximum_booking_hours_per_week: 9, max_automatic_approval_hour: 1)
        ["abc", "2.5", "-2", "1e3"].each do |bad|
          patch admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id), params: { max_hours: bad }
          expect(response).to redirect_to(edit_admin_space_path(id: space.id))
          expect(flash[:alert]).to eq("The limit must be a whole number of hours, or -1 to remove it.")
          patch admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id), params: { max_weekly_hours: bad }
          expect(flash[:alert]).to eq("The limit must be a whole number of hours, or -1 to remove it.")
          patch admin_space_set_max_automatic_approval_hour_path(space_id: space.id, sub_space_id: room.id), params: { auto_approve_hours: bad }
          expect(flash[:alert]).to eq("The limit must be a whole number of hours, or -1 to remove it.")
        end
        expect(room.reload).to have_attributes(maximum_booking_duration: 3, maximum_booking_hours_per_week: 9, max_automatic_approval_hour: 1)
      end

      it "names the refused limit in French" do
        patch admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id), params: { max_hours: "abc", locale: "fr" }
        expect(flash[:alert]).to eq("La limite doit être un nombre entier d'heures, ou -1 pour la retirer.")
      end

      it "delete_sub_space refuses a room that has bookings and keeps the room, bookings and statuses" do
        booking = create(:sub_space_booking, :with_old_status_row, sub_space: room)
        status_id = booking.sub_space_booking_status_id
        delete admin_space_delete_sub_space_path(space_id: space.id, id: room.id)
        expect(response).to redirect_to(edit_admin_space_path(id: space.id))
        expect(flash[:alert]).to include("bookings")
        expect(flash[:notice]).to be_nil
        expect(SubSpace.exists?(room.id)).to be(true)
        expect(SubSpaceBooking.exists?(booking.id)).to be(true)
        expect(SubSpaceBookingStatus.exists?(status_id)).to be(true)
      end

      it "delete_sub_space removes a room that has no bookings" do
        delete admin_space_delete_sub_space_path(space_id: space.id, id: room.id)
        expect(flash[:notice]).to eq("Sub Space deleted!")
        expect(SubSpace.exists?(room.id)).to be(false)
      end

      it "creates a sub space that needs no approval when the box was not ticked" do
        put admin_space_create_sub_space_path(space_id: space.id), params: { name: "Room E" }
        expect(SubSpace.find_by!(name: "Room E").approval_required).to be(false)
      end

      it "asks for a name when a new or renamed sub space sends none" do
        expect { put admin_space_create_sub_space_path(space_id: space.id) }.not_to change(SubSpace, :count)
        expect(flash[:alert]).to eq("Please enter a name for the sub space")
        patch admin_space_update_sub_space_path(space_id: space.id, id: room.id)
        expect(flash[:alert]).to eq("Sub Space name cannot be blank.")
        expect(room.reload.name).to eq("Room A")
      end

      it "reads an empty hours field as not entered" do
        room.update!(maximum_booking_duration: 3)
        missing = "Choose a sub space and enter the number of hours for the "
        duration = admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id)
        [{ max_hours: "" }, { max_hours: "", max_weekly_hours: "" }].each do |params|
          patch duration, params: params
          expect(response).to redirect_to(edit_admin_space_path(id: space.id))
          expect(flash[:alert]).to eq("#{missing}limit you want to change.")
        end
        patch admin_space_set_max_automatic_approval_hour_path(space_id: space.id, sub_space_id: room.id),
              params: { auto_approve_hours: "" }
        expect(response).to redirect_to(edit_admin_space_path(id: space.id))
        expect(flash[:alert]).to eq("#{missing}automatic approval limit.")
        expect(room.reload.maximum_booking_duration).to eq(3)
      end

      it "sets the limit of the chosen sub space only, reading a leading zero as a decimal number" do
        other = create(:sub_space, space: space, name: "Room B", maximum_booking_duration: 2)
        patch admin_space_set_max_booking_duration_path(space_id: space.id, sub_space_id: room.id),
              params: { max_hours: "08" }
        expect(response).to redirect_to(edit_admin_space_path(id: space.id, anchor: "sub_space_area"))
        expect(room.reload.maximum_booking_duration).to eq(8)
        expect(other.reload.maximum_booking_duration).to eq(2)
      end
    end

    describe "space attributes",
      mutant_expression: [
        "Admin::SpacesController#update_name",
        "Admin::SpacesController#update_max_capacity",
        "Admin::SpacesController#update_keycode",
      ] do
      it "update_name renames and redirects back" do
        post admin_space_update_name_path(space_id: space.id), params: { name: "Gamma" }
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("Space Name updated !")
        expect(space.reload.name).to eq("Gamma")
      end

      it "update_name redirects back with the validation error on a blank or duplicate name" do
        create(:space, name: "Taken")
        { "" => "A name is required for the space", "Taken" => "A space with that name already exists" }.each do |bad, message|
          post admin_space_update_name_path(space_id: space.id), params: { name: bad }
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to eq(message)
          expect(space.reload.name).to eq("Alpha")
        end
      end

      it "update_name gives the validation error in French" do
        create(:space, name: "Taken")
        post admin_space_update_name_path(space_id: space.id), params: { name: "Taken", locale: "fr" }
        expect(flash[:alert]).to eq("Un espace portant ce nom existe déjà")
      end

      it "update_max_capacity stores a positive number, and 0 or blank as no limit" do
        post update_max_capacity_admin_spaces_path, params: { space_id: space.id, max_capacity: "12" }
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("Space Capacity updated!")
        expect(space.reload.max_capacity).to eq(12)
        [ "0", "" ].each do |no_limit|
          post update_max_capacity_admin_spaces_path, params: { space_id: space.id, max_capacity: no_limit }
          expect(space.reload.max_capacity).to be_nil
          space.update!(max_capacity: 12)
        end
      end

      it "update_keycode saves any string" do
        patch update_keycode_admin_spaces_path, params: { space_id: space.id, keycode: "9999" }
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("Space keycode updated!")
        expect(space.reload.keycode).to eq("9999")
      end
    end

    describe "space managers",
      mutant_expression: [
        "Admin::SpacesController#add_space_manager",
        "Admin::SpacesController#remove_space_manager",
      ] do
      let(:manager) { create(:user, :admin) }

      it "adds an admin as manager and redirects to the index" do
        patch add_space_manager_admin_spaces_path, params: { space_id: space.id, space_manager_id: manager.id }
        expect(response).to redirect_to(admin_spaces_path)
        expect(flash[:notice]).to eq("Successfully added space manager")
        expect(space.reload.space_managers).to eq([manager])
      end

      it "refuses non-admins, duplicates and the -1 placeholder" do
        patch add_space_manager_admin_spaces_path, params: { space_id: space.id, space_manager_id: create(:user, :staff).id }
        expect(response).to redirect_to(admin_spaces_path)
        expect(flash[:alert]).to start_with("The space manager was not added. ")
        SpaceManagerJoin.create!(user: manager, space: space)
        patch add_space_manager_admin_spaces_path, params: { space_id: space.id, space_manager_id: manager.id }
        expect(flash[:alert]).to start_with("The space manager was not added. ")
        patch add_space_manager_admin_spaces_path, params: { space_id: space.id, space_manager_id: -1 }
        expect(flash[:alert]).to eq("Please select an admin")
        expect(SpaceManagerJoin.count).to eq(1)
      end

      it "goes back to the list, or the page it came from, when no admin is chosen" do
        patch add_space_manager_admin_spaces_path, params: { space_id: space.id, space_manager_id: -1 }
        expect(response).to redirect_to(admin_spaces_path)
        referer = "http://www.example.com/admin/spaces/#{space.id}/edit"
        patch add_space_manager_admin_spaces_path, params: { space_id: space.id, space_manager_id: -1 },
                                                   headers: { "HTTP_REFERER" => referer }
        expect(response).to redirect_to(referer)
        expect(SpaceManagerJoin.count).to eq(0)
      end

      it "says the manager is unknown when none is named" do
        patch remove_space_manager_admin_spaces_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("Cannot find space manager")
      end

      it "removes a manager, or alerts when the join is unknown" do
        join = SpaceManagerJoin.create!(user: manager, space: space)
        patch remove_space_manager_admin_spaces_path, params: { space_manager_join_id: join.id }
        expect(response).to redirect_to(admin_spaces_path)
        expect(flash[:notice]).to eq("Successfully removed space manager")
        expect(SpaceManagerJoin.exists?(join.id)).to be(false)
        patch remove_space_manager_admin_spaces_path, params: { space_manager_join_id: join.id }
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("Cannot find space manager")
      end
    end

    describe "destroy (two-admin approval)",
      mutant_expression: %w[
        Admin::SpacesController#destroy
        Admin::SpacesController#advance_space_deletion
        Admin::SpacesController#confirm_space_deletion
        Admin::SpacesController#refuse_space_deletion_request
      ] do
      # The route is DELETE /admin/spaces/:space_id/edit but the action reads params[:id].
      def destroy_space(input, id: space.id)
        delete admin_space_destroy_path(space_id: space.id), params: { id: id, admin_input: input }
      end

      it "rejects wrong confirmation text" do
        destroy_space("alpha")
        expect(response).to redirect_to(admin_spaces_path)
        expect(flash[:alert]).to eq("The text you typed does not match the space name, so nothing was deleted.")
        expect(space.reload.destroy_admin_id).to be_nil
      end

      it "detaches only the deleted space's pi readers" do
        other = create(:pi_reader, space: create(:space))
        create(:pi_reader, space: space)
        space.update!(destroy_admin_id: create(:user, :admin).id)
        destroy_space("ALPHA")
        expect(Space.exists?(space.id)).to be(false)
        expect(other.reload.space_id).to be_present
      end

      it "asks for the confirmation text when none is sent" do
        delete admin_space_destroy_path(space_id: space.id), params: { id: space.id }
        expect(response).to redirect_to(admin_spaces_path)
        expect(flash[:alert]).to eq("The text you typed does not match the space name, so nothing was deleted.")
        expect(space.reload.destroy_admin_id).to be_nil
      end

      it "first admin only records a destroy request; a second admin destroys and detaches pi readers" do
        reader = create(:pi_reader, space: space)
        destroy_space("ALPHA")
        expect(response).to redirect_to(admin_spaces_path)
        expect(flash[:notice]).to eq("The destroy request has been submitted, a second admin will need to approve it for the space to be destroyed.")
        expect(space.reload.destroy_admin_id).to eq(admin.id)

        destroy_space("ALPHA") # same admin again: just re-records the request
        expect(Space.exists?(space.id)).to be(true)

        second = sign_in_as(:admin)
        expect { destroy_space("ALPHA") }.to change(Space, :count).by(-1)
        expect(flash[:notice]).to eq("Space deleted!")
        expect(reader.reload.space_id).to be_nil
        expect(second).to be_present
      end

      it "keeps the space, its pi readers and its request state, and says why, when a signed walk-in sheet refuses the delete" do
        create(:walk_in_safety_sheet, :is_adult, user: create(:user), space: space)
        reader = create(:pi_reader, space: space)
        space.update!(destroy_admin_id: admin.id)
        sign_in_as(:admin)

        expect { destroy_space("ALPHA") }.not_to change(Space, :count)

        expect(response).to redirect_to(admin_spaces_path)
        expect(flash[:alert]).to include("walk in safety sheets")
        expect(flash[:notice]).to be_nil
        expect(space.reload.destroy_admin_id).to be_nil
        expect(reader.reload.space_id).to eq(space.id)
      end

      it "clears the admin's own pending request once the space has history" do
        space.update!(destroy_admin_id: admin.id)
        create(:event, space: space)

        destroy_space("ALPHA")

        expect(flash[:alert]).to eq("Cannot delete record because dependent events exist")
        expect(space.reload.destroy_admin_id).to be_nil
      end

      # One record of each kind that keeps a space, with the name the message gives it.
      history = {
        "contact entries" => -> { create(:contact_info, space_id: space.id) },
        "events" => -> { create(:event, space: space) },
        "shadowing hours" => -> { create(:shadowing_hour, space: space) },
        "kiosk sign-ins" => lambda do
          user = create(:user)
          KioskSignEvent.create!(actor: user, visitor: user, space: space, action: "sign_in", created_at: Time.current)
        end,
        "card reader logs" => -> { TapBoxLog.create!(event_type: TapBoxLog::INFO, message: "tap", space: space) },
        "trainings first created for this space" => -> { create(:training, space_id: space.id) },
        "keys" => -> { create(:key, :regular_key_type, space: space) },
        "key requests" => -> { create(:key_request, :all_questions_answered, space: space) },
        "old staff shifts" => lambda do
          Shift.create!(space_id: space.id, start_datetime: 1.day.ago, end_datetime: 1.hour.ago)
        end
      }

      history.each do |name, make|
        it "refuses both the request and the confirmation while the space has #{name}, and changes nothing" do
          record = instance_exec(&make)
          reader = create(:pi_reader, space: space)

          refusal = "Cannot delete record because dependent #{name} exist"

          destroy_space("ALPHA")
          expect(flash[:alert]).to eq(refusal)
          expect(space.reload.destroy_admin_id).to be_nil

          space.update!(destroy_admin_id: admin.id)
          sign_in_as(:admin)
          expect { destroy_space("ALPHA") }.not_to(change { [Space.count, SubSpace.count, record.reload.attributes] })

          expect(response).to redirect_to(admin_spaces_path)
          expect(flash[:alert]).to eq("The space was not deleted. #{refusal}")
          expect(flash[:notice]).to be_nil
          expect(space.reload.destroy_admin_id).to be_nil
          expect(reader.reload.space_id).to eq(space.id)
        end
      end

      it "records no request and says why when the space no longer saves (a blank name stored earlier)" do
        space.update_columns(name: "")

        destroy_space("")

        expect(response).to redirect_to(admin_spaces_path)
        expect(flash[:notice]).to be_nil
        expect(flash[:alert]).to eq("The deletion request was not recorded. A name is required for the space")
        expect(space.reload.destroy_admin_id).to be_nil
      end

      it "404s without the id param (the route only supplies space_id)" do
        delete admin_space_destroy_path(space_id: space.id), params: { admin_input: "ALPHA" }
        expect(response).to have_http_status(:not_found)
      end
    end

    describe "update_staff_needed_calendars",
      mutant_expression: ["Admin::SpacesController#update_staff_needed_calendars",
                          "Admin::SpacesController#submitted_calendars"] do
      let(:url) { "https://cal.test/a.ics" }

      let(:refused_link) do
        "Calendars were not saved (nothing changed): Calendar url must be an http or https link"
      end

      def save_calendars(space_id: space.id, **extra)
        put update_staff_needed_calendars_admin_spaces_path, params: { space_id: space_id }.merge(extra)
      end

      it "queues a download of the space's links once they are saved, and nothing when they are refused" do
        expect { save_calendars(staff_needed_calendar: [url]) }
          .to have_enqueued_job(ImportedCalendarRefreshJob).with(space_id: space.id.to_s)
        expect { save_calendars(staff_needed_calendar: [url], staff_needed_calendar_role: ["bogus"]) }
          .not_to have_enqueued_job(ImportedCalendarRefreshJob)
      end

      it "forgets a remembered failure of the links saved again, so the next load downloads them" do
        allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
        link = "https://new.test/a.ics"
        empty = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nEND:VCALENDAR\r\n"
        stub_request(:get, link).to_return({ status: 500 }, { body: empty })
        expect(ImportedCalendar.load(link, name: "x", color: nil)).to be_failed

        save_calendars(staff_needed_calendar: [link])

        expect(ImportedCalendar.load(link, name: "x", color: nil)).not_to be_failed
      end

      it "answers a value that is not a text as any other link" do
        save_calendars(staff_needed_calendar: [{ link: "x" }])
        expect(flash[:alert]).to eq(refused_link)
      end

      it "saves nothing and says why when a link cannot be fetched" do
        old = StaffNeededCalendar.create!(space: space, calendar_url: "https://old.test/x.ics")

        expect { save_calendars(staff_needed_calendar: [old.calendar_url, "htps://cal.test/a.ics"]) }
          .not_to have_enqueued_job(ImportedCalendarRefreshJob)

        expect(flash[:alert]).to eq(refused_link)
        expect(flash[:notice]).to be_nil
        expect(StaffNeededCalendar.where(space: space).pluck(:id)).to eq([old.id])
      end

      it "saves the rest of the list beside a link the space already held that would now be refused" do
        old = StaffNeededCalendar.create!(space: space, calendar_url: "https://old.test/x.ics")
        old.update_columns(calendar_url: "old.test/x.ics")

        save_calendars(staff_needed_calendar: ["old.test/x.ics", url], staff_needed_calendar_name: %w[Old New])

        expect(flash[:notice]).to eq("Calendars updated successfully.")
        expect(StaffNeededCalendar.where(space: space).pluck(:calendar_url)).to contain_exactly("old.test/x.ics", url)
      end

      it "takes a held link that comes back with a blank at its end, or twice, as held" do
        StaffNeededCalendar.create!(space: space, calendar_url: url).update_columns(calendar_url: "old.test/x.ics")

        save_calendars(staff_needed_calendar: ["old.test/x.ics ", "old.test/x.ics"])

        expect(flash[:notice]).to eq("Calendars updated successfully.")
        expect(StaffNeededCalendar.where(space: space).pluck(:calendar_url))
          .to contain_exactly("old.test/x.ics ", "old.test/x.ics")
      end

      it "does not let the request say a link is already held" do
        save_calendars(staff_needed_calendar: ["old.test/x.ics"], link_already_stored: true,
                       staff_needed_calendar_link_already_stored: ["true"])

        expect(flash[:alert]).to start_with("Calendars were not saved")
        expect(StaffNeededCalendar.where(space: space)).to be_empty
      end

      it "does not take a refused link as held because another space holds it" do
        StaffNeededCalendar.create!(space: create(:space), calendar_url: "https://old.test/x.ics")
          .update_columns(calendar_url: "old.test/x.ics")

        save_calendars(staff_needed_calendar: ["old.test/x.ics"])

        expect(flash[:alert]).to start_with("Calendars were not saved")
        expect(StaffNeededCalendar.where(space: space)).to be_empty
      end

      it "alerts when space_id is missing" do
        put update_staff_needed_calendars_admin_spaces_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("errors.admin.spaces.calendar_space_missing", locale: :en))
      end

      it "replaces all calendars (new rows each save), skipping blank urls and blank roles" do
        old = StaffNeededCalendar.create!(space: space, calendar_url: "https://old.test/x.ics")
        save_calendars(staff_needed_calendar: [url, ""], staff_needed_calendar_name: ["Cal", "Blank"],
                       staff_needed_calendar_color: ["#112233", "#000000"], staff_needed_calendar_role: ["", "x"])
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("Calendars updated successfully.")
        expect(StaffNeededCalendar.exists?(old.id)).to be(false)
        expect(StaffNeededCalendar.where(space: space).count).to eq(1)
        expect(StaffNeededCalendar.last).to have_attributes(calendar_url: url, name: "Cal", color: "#112233", role: nil)
      end

      it "replaces the calendars of the chosen space only" do
        elsewhere = StaffNeededCalendar.create!(space: create(:space), calendar_url: "https://old.test/other.ics")
        save_calendars(staff_needed_calendar: [url])
        expect(StaffNeededCalendar.exists?(elsewhere.id)).to be(true)
        expect(StaffNeededCalendar.where(space: space).map(&:calendar_url)).to eq([url])
      end

      it "keeps the calendars after a blank url, and takes one opening-hours calendar" do
        save_calendars(staff_needed_calendar: ["", url], staff_needed_calendar_name: ["", "Hours"],
                       staff_needed_calendar_role: ["", "open_hours"])
        expect(flash[:notice]).to eq("Calendars updated successfully.")
        expect(StaffNeededCalendar.where(space: space).map { |c| [c.name, c.role] }).to eq([["Hours", "open_hours"]])
      end

      it "stores nothing when the space field is empty" do
        expect { save_calendars(space_id: "", staff_needed_calendar: [url]) }.not_to change(StaffNeededCalendar, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("errors.admin.spaces.calendar_space_missing", locale: :en))
      end

      it "goes back to the page it came from, whether the calendars were saved or not" do
        referer = "http://www.example.com/admin/spaces/#{space.id}/edit"
        [{ staff_needed_calendar: [url] }, { space_id: "" },
         { staff_needed_calendar: [url], staff_needed_calendar_role: ["bogus"] },
         { staff_needed_calendar: [url, url], staff_needed_calendar_role: %w[open_hours open_hours] }].each do |params|
          put update_staff_needed_calendars_admin_spaces_path, params: { space_id: space.id }.merge(params),
                                                               headers: { "HTTP_REFERER" => referer }
          expect(response).to redirect_to(referer)
        end
      end

      it "goes home after a refusal when the page it came from is unknown" do
        [{ space_id: "" }, { staff_needed_calendar: [url], staff_needed_calendar_role: ["bogus"] },
         { staff_needed_calendar: [url, url], staff_needed_calendar_role: %w[open_hours open_hours] }].each do |params|
          put update_staff_needed_calendars_admin_spaces_path, params: { space_id: space.id }.merge(params)
          expect(response).to redirect_to(root_path)
        end
      end

      it "clears everything when saved with no urls" do
        StaffNeededCalendar.create!(space: space, calendar_url: "https://old.test/x.ics")
        save_calendars
        expect(StaffNeededCalendar.where(space: space)).to be_empty
        expect(flash[:notice]).to eq("Calendars updated successfully.")
      end

      it "opens the failure flash in French for a French request" do
        put update_staff_needed_calendars_admin_spaces_path(locale: "fr"),
            params: { space_id: space.id, staff_needed_calendar: [url], staff_needed_calendar_role: ["bogus"] }
        expect(flash[:alert]).to start_with("Les calendriers n'ont pas été enregistrés (rien n'a changé) :")
      end

      it "saves nothing and flashes an error when a calendar has an invalid role" do
        keep = StaffNeededCalendar.create!(space: space, calendar_url: "https://old.test/x.ics")
        save_calendars(staff_needed_calendar: [url], staff_needed_calendar_role: ["bogus"])
        expect(flash[:notice]).to be_nil
        expect(flash[:alert]).to include("Calendars were not saved").and include("Role")
        expect(StaffNeededCalendar.where(space: space)).to eq([keep])
      end

      it "allows only one open_hours calendar and keeps existing rows when refused" do
        keep = StaffNeededCalendar.create!(space: space, calendar_url: "https://old.test/x.ics")
        save_calendars(staff_needed_calendar: [url, "https://cal.test/b.ics"],
                       staff_needed_calendar_role: %w[open_hours open_hours])
        expect(flash[:alert]).to eq("Only one calendar can be assigned the 'open_hours' role.")
        expect(StaffNeededCalendar.where(space: space)).to eq([keep])
      end

      it "500s (FK violation) for an unknown space id and stores nothing" do
        save_calendars(space_id: 0, staff_needed_calendar: [url])
        expect(response).to have_http_status(:internal_server_error)
        expect(StaffNeededCalendar.count).to eq(0)
      end
    end
  end
end
