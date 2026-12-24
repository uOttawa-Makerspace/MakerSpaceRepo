# frozen_string_literal: true

require "rails_helper"

# Characterization spec for Admin::UsersController: the admin-only user
# management matrix (guest / regular / volunteer / staff / admin), role
# changes, soft delete + restore, lock toggle, rename, search and listing.
# Chunk 9 "Identity".
#
# Every action sits behind AdminAreaController#ensure_admin, which redirects
# a guest to the login page and any other non-admin to "/" with no flash; there are no
# per-action staff exceptions. Impersonation does not exist in this app.

RSpec.describe "Admin::Users (HTTP contract)", type: :request, mutant_expression: "Admin::UsersController*" do
  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin) }
  let(:staff) { create(:user, :staff) }
  let(:regular) { create(:user, :regular_user) }
  let(:volunteer) { create(:user, :volunteer) }
  let!(:target) { create(:user, :regular_user) }

  before { block_external_http! }

  def login!(u, pw: password)
    post login_authentication_path, params: { username_email: u.username, password: pw }
    u
  end

  def as(role)
    @guest = role == :guest
    case role
    when :guest then nil
    when :regular then login!(regular)
    when :volunteer then login!(volunteer)
    when :staff then login!(staff)
    when :admin then login!(admin)
    end
  end

  NON_ADMINS = %i[guest regular volunteer staff].freeze

  def expect_bounced
    expect_admin_area_bounce(guest: @guest)
  end

  describe "authorization matrix: non-admins are bounced to / and nothing changes" do
    NON_ADMINS.each do |role|
      context "as #{role}" do
        before { as(role) }

        it "GET index/search/show/edit/manage_roles" do
          [admin_users_path, search_admin_users_path(q: "a"), admin_user_path(target),
           edit_admin_user_path(target), manage_roles_admin_users_path].each do |path|
            get path
            expect_bounced
          end
        end

        it "PATCH update does not touch the user" do
          patch admin_user_path(target), params: { user: { gender: "Female" } }
          expect_bounced
          expect(target.reload.gender).to eq("Male")
        end

        it "PATCH set_role does not change roles" do
          patch set_role_admin_users_path, params: { role: "admin", user_ids: [target.id] }
          expect_bounced
          expect(target.reload.role).to eq("regular_user")
        end

        it "DELETE delete_user does not soft-delete" do
          delete delete_user_admin_users_path, params: { id: target.id, password: password }
          expect_bounced
          expect(target.reload.deleted).to be(false)
        end

        it "PATCH restore_user / PUT toggle_lock_user / PATCH rename_user are refused" do
          target.update_columns(deleted: true)
          patch restore_user_admin_users_path, params: { id: target.id }
          expect_bounced
          expect(User.unscoped.find(target.id).deleted).to be(true)
          User.unscoped.where(id: target.id).update_all(deleted: false)

          put toggle_lock_user_admin_users_path, params: { id: target.id }
          expect_bounced
          expect(target.reload.locked).to be(false)

          patch rename_user_admin_users_path, params: { id: target.id, rename: "renamedx" }
          expect_bounced
          expect(target.reload.username).not_to eq("renamedx")
        end

        it "DELETE delete_repository does not destroy" do
          repo = create(:repository)
          delete delete_repository_admin_users_path, params: { id: repo.id }
          expect_bounced
          expect(Repository.exists?(repo.id)).to be(true)
        end
      end
    end
  end

  describe "listing (admin)" do
    before { login!(admin) }

    # N+1 pinned
    it "index defaults to newest users" do
      get admin_users_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(target.username)
    end

    it "index p=signed_in_users shows active lab sessions" do
      get admin_users_path(p: "signed_in_users")
      expect(response).to have_http_status(:ok)
    end

    it "index p=signed_in_users filters by the reader's location" do
      space = create(:space)
      reader = create(:pi_reader, pi_location: "Main Room", space: space)
      other_reader = create(:pi_reader, pi_location: "Back Room", space: space)
      here = create(:user, :regular_user)
      there = create(:user, :regular_user)
      create(:lab_session, user_id: here.id, space: space, mac_address: reader.pi_mac_address,
                           sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      create(:lab_session, user_id: there.id, space: space, mac_address: other_reader.pi_mac_address,
                           sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)

      get admin_users_path(p: "signed_in_users", location: "main room")

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(here.username)
      expect(response.body).not_to include(there.username)
    end

    it "index p=signed_in_users lists a session once when two readers share an address" do
      space = create(:space)
      reader = create(:pi_reader, pi_location: "Main Room", space: space)
      twin = create(:pi_reader, pi_location: "Main Room", space: space)
      twin.update_column(:pi_mac_address, reader.pi_mac_address)
      create(:lab_session, user_id: target.id, space: space, mac_address: reader.pi_mac_address,
                           sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)

      get admin_users_path(p: "signed_in_users")
      appearances = response.body.scan(target.username).size
      get admin_users_path(p: "signed_in_users", location: "Main Room")

      expect(response.body.scan(target.username).size).to eq(appearances)
    end

    it "index: unknown p redirects with 'Invalid parameters!'" do
      get admin_users_path(p: "bogus")
      expect(response).to redirect_to(admin_users_path)
      expect(flash[:alert]).to eq("Invalid parameters!")
    end

    it "index: sort whitelist rejects unknown columns" do
      get admin_users_path(sort: "password", direction: "asc")
      expect(response).to redirect_to(admin_users_path)
      expect(flash[:alert]).to eq("Invalid parameters!")
    end

    # N+1 pinned
    it "index: accepts whitelisted sort" do
      get admin_users_path(sort: "username", direction: "asc")
      expect(response).to have_http_status(:ok)
    end

    it "index lists soft-deleted users too" do
      gone = create(:user, :regular_user, deleted: true)
      get admin_users_path
      expect(response.body).to include(gone.username)
    end

    # N+1 pinned
    it "index includes inactive users" do
      idle = create(:user, :regular_user, deactivated_at: Time.current)
      get admin_users_path
      expect(response.body).to include(idle.username)
    end

    it "search without q shows the search page with a message to enter a name or email" do
      get search_admin_users_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Enter a name or email to search")
      # visible text only: every page carries the widget texts (such as "No results found") in a data attribute
      expect(Nokogiri::HTML(response.body).text).not_to include("No results")
    end

    it "search labels the filter select for assistive technology" do
      get search_admin_users_path(q: target.username)
      expect(response.body).to match(/<select[^>]*id="filter"[^>]*aria-label="Search by"|<select[^>]*aria-label="Search by"[^>]*id="filter"/)
    end

    it "search with at least one hit renders the result" do
      get search_admin_users_path(q: target.username, filter: "Username")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(target.username)
    end

    it "the list shows each user as a row with no selection checkboxes or bulk form" do
      get admin_users_path
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("table#admin-index td a[href='#{admin_user_path(target)}']")).not_to be_empty
      expect(doc.css("input[type=checkbox], input#select-all")).to be_empty
      expect(doc.css("form[action='#{admin_users_path}']")).to be_empty
      expect(doc.css("table#admin-index th").size).to eq(5)
      expect(doc.at_css("table#admin-index td.link-table").parent.css("td").size).to eq(5)
    end

    it "search lists every hit as a row linking to the user, with no selection checkboxes or bulk form" do
      get search_admin_users_path(q: target.username, filter: "Username")
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("table.admin-table td a[href='#{admin_user_path(target)}']")).not_to be_empty
      expect(doc.css("input[type=checkbox], input#select-all, select#bulk_certifications")).to be_empty
      expect(doc.css("form[action='#{admin_users_path}']")).to be_empty
    end

    it "search shows when a hit last signed in" do
      create(:lab_session, user: target, sign_in_time: 3.hours.ago, sign_out_time: 2.hours.ago)
      get search_admin_users_path(q: target.username, filter: "Username")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("about 3 hours ago")
    end

    it "search with no hit renders 200 (empty), and soft-deleted users are hits too" do
      get search_admin_users_path(q: "zzznomatchzzz")
      expect(response).to have_http_status(:ok)
      gone = create(:user, :regular_user, deleted: true, name: "Ghostly Gus")
      get search_admin_users_path(q: gone.username)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Ghostly Gus")
    end

    it "search rejects an unknown sort" do
      get search_admin_users_path(q: "a", sort: "password", direction: "asc")
      expect(response).to redirect_to(admin_users_path)
      expect(flash[:alert]).to eq("Invalid parameters!")
    end

    it "show renders for any user, soft-deleted ones included" do
      get admin_user_path(target)
      expect(response).to have_http_status(:ok)
      gone = create(:user, :regular_user, deleted: true)
      get admin_user_path(gone)
      expect(response).to have_http_status(:ok)
    end

    it "show gives visit times in the app time zone (Toronto), whatever the server's own zone" do
      original_tz = ENV.fetch("TZ", nil)
      ENV["TZ"] = "Asia/Tokyo"
      travel_to(Time.zone.local(2026, 11, 13, 16, 0)) do
        create(:lab_session, user: target, sign_in_time: Time.zone.local(2026, 11, 13, 9, 15),
                             sign_out_time: Time.zone.local(2026, 11, 13, 11, 45, 30))
        get admin_user_path(target)
      end

      cells = Nokogiri::HTML(response.body).css(".admin-table td").map { |td| td.text.strip }
      expect(cells.first(2)).to eq(["November 13, 2026 09:15:00", "November 13, 2026 11:45:30"])
    ensure
      ENV["TZ"] = original_tz
    end

    it "show links the web address of a user only when it is an http(s) address" do
      target.update_columns(url: "https://example.org/me")
      get admin_user_path(target)
      expect(response.body).to include('<a href="https://example.org/me">example.org/me</a>')

      target.update_columns(url: "javascript:alert(1)")
      get admin_user_path(target)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("javascript:alert")
    end

    it "edit renders" do
      get edit_admin_user_path(target)
      expect(response).to have_http_status(:ok)
    end

    it "edit refuses a username that is a route name and shows why" do
      old = target.username
      patch admin_user_path(target), params: { user: { username: "Admin" } }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include("is reserved")
      expect(target.reload.username).to eq(old)
    end

    it "edit keeps stored values the form's options do not list (legacy faculty, long student id)" do
      target.update_columns(faculty: "Common Law", student_id: "1234567890123")
      get edit_admin_user_path(target)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("select[name='user[faculty]'] option[selected]")&.[]("value")).to eq("Common Law")
      student_id = page.at_css("input[name='user[student_id]']")
      expect(student_id["value"]).to eq("1234567890123")
      expect(student_id["pattern"]).to be_nil
      expect(student_id["maxlength"]).to be_nil
    end

    it "edit form saves another field for a user with a legacy faculty and a long student id, and still refuses new invalid values" do
      student = create(:user, :regular_user, :student)
      student.update_columns(faculty: "Law Society", student_id: "1234567890123")
      patch admin_user_path(student),
            params: { user: { name: "Renamed", faculty: "Law Society", student_id: "1234567890123" } }
      expect(response).to redirect_to(edit_admin_user_path(student))
      student.reload
      expect([student.name, student.faculty, student.student_id]).to eq(["Renamed", "Law Society", "1234567890123"])

      patch admin_user_path(student), params: { user: { faculty: "Made Up" } }
      expect(response).to have_http_status(:unprocessable_entity)
      patch admin_user_path(student), params: { user: { student_id: "123" } }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(student.reload.faculty).to eq("Law Society")
    end

    it "refuses blanking a student's id, marks the field required for students only" do
      student = create(:user, :regular_user, :student)
      patch admin_user_path(student), params: { user: { student_id: "" } }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(student.reload.student_id).to be_present

      get edit_admin_user_path(student)
      expect(response.body).to match(/<label class="form-label required" for="user_student_id"/)
      get edit_admin_user_path(target)
      expect(response.body).not_to match(/<label class="form-label required" for="user_student_id"/)
    end

    it "manage_roles renders" do
      get manage_roles_admin_users_path
      expect(response).to have_http_status(:ok)
    end

    it "manage_roles lists the admins and the staff, each table by name ignoring case" do
      admin.update!(name: "Zed Admin")
      create(:user, :admin, name: "bravo admin")
      create(:user, :admin, name: "Alpha Admin")
      create(:user, :staff, name: "yan staff")
      create(:user, :staff, name: "Bea Staff")
      create(:user, :regular_user, name: "Aaron Regular")

      get manage_roles_admin_users_path

      page = Nokogiri::HTML(response.body)
      names = ->(table) { page.css("#{table} tr:has(td a) td:first-child").map { |cell| cell.text.strip } }
      expect(names.call("#admin_table")).to eq(["Alpha Admin", "bravo admin", "Zed Admin"])
      expect(names.call("#staff_table")).to eq(["Bea Staff", "yan staff"])
    end

    it "manage_roles lists the volunteer program members by name ignoring case, and nobody else" do
      later = create(:user, :regular_user, name: "bravo volunteer")
      earlier = create(:user, :regular_user, name: "Alpha Volunteer")
      other_program = create(:user, :regular_user, name: "Aaron Developer")
      create(:program, :volunteer_program, user: later)
      create(:program, :volunteer_program, user: earlier)
      create(:program, :development_program, user: other_program)

      get manage_roles_admin_users_path

      page = Nokogiri::HTML(response.body)
      expect(page.css("td.username-cell").map { |cell| cell.text.strip }).to eq([earlier.username, later.username])
      expect(page.css("td.name-cell").map { |cell| cell.text.strip }).to eq(["Alpha Volunteer", "bravo volunteer"])
      expect(page.css("td.email-cell").map { |cell| cell.text.strip }).to eq([earlier.email, later.email])
    end

    it "manage_roles ticks each admin's and staff member's spaces in a number of queries that does not grow with them", :aggregate_failures do
      spaces = create_list(:space, 2)
      add_people = lambda do
        create(:staff_space, user: create(:user, :staff), space: spaces[0])
        create(:staff_space, user: create(:user, :admin), space: spaces[1])
        both = create(:user, :staff)
        spaces.each { |space| create(:staff_space, user: both, space: space) }
      end
      add_people.call
      get manage_roles_admin_users_path # warm caches
      few = count_queries { get manage_roles_admin_users_path }
      2.times { add_people.call }
      many = count_queries { get manage_roles_admin_users_path }
      expect(many).to eq(few)

      ticked = Nokogiri::HTML(response.body).css("input.set-user-space-button[checked]")
                       .map { |box| [box["data-user-id"].to_i, box["data-space-id"].to_i] }
      expect(ticked).to match_array(StaffSpace.where(user: User.where(role: %w[admin staff])).pluck(:user_id, :space_id))
    end

    describe "space buttons" do
      def luminance(hex)
        r, g, b = hex.delete("#").scan(/../).map { |c| c.hex / 255.0 }.map { |c| c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4 }
        (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
      end

      def ratio(fg, bg)
        hi, lo = [luminance(fg), luminance(bg)].sort.reverse
        (hi + 0.05) / (lo + 0.05)
      end

      # One space per palette colour (the colour follows the space id).
      let!(:spaces) { create_list(:space, 10) }

      it "keeps the palette colour as the border and fill, with readable text in the outline, hover and checked states" do
        get manage_roles_admin_users_path
        rules = response.body.scan(/\.btn-outline-space-(\d+) \{([^}]*)\}/m).to_h { |id, css| [id.to_i, css.scan(/--bs-btn-([\w-]+): ([^;]+);/).to_h] }
        ratios = {}

        Space.all.each do |space|
          vars = rules.fetch(space.id)
          hex = space.assigned_color_hex
          expect(vars).to include("color" => "var(--bs-body-color)", "border-color" => hex, "hover-bg" => hex,
                                  "hover-border-color" => hex, "active-bg" => hex, "active-border-color" => hex)
          expect(vars["hover-color"]).to eq(space.assigned_color_text)
          expect(vars["active-color"]).to eq(space.assigned_color_text)
          ratios[hex] = ratio(vars["hover-color"], hex)
        end

        expect(ratios.size).to eq(10)
        expect(ratios.values.min).to be >= 4.5
        # Outline text is the body colour on the page background, in both themes.
        expect(ratio("#212529", "#ffffff")).to be >= 4.5
        expect(ratio("#dee2e6", "#212529")).to be >= 4.5
      end

      it "keeps the space name out of the page stylesheet and out of the button class" do
        space = Space.first
        space.update_columns(name: "x{color:red} .y")
        get manage_roles_admin_users_path
        style = response.body[/<style>.*?<\/style>/m]
        expect(style).not_to include("color:red")
        expect(response.body).to include("btn-outline-primary btn-outline-space-#{space.id}")
      end
    end
  end

  describe "PATCH /admin/users/:id (update)", mutant_expression: "Admin::UsersController#update" do
    before { login!(admin) }

    it "updates the permitted profile fields; role and email are not set here" do
      patch admin_user_path(target),
            params: { user: { gender: "Female", name: "New Name", role: "admin", email: "x@y.z" } }
      expect(response).to redirect_to(edit_admin_user_path(target))
      expect(flash[:notice]).to eq("User information updated")
      target.reload
      expect(target.gender).to eq("Female")
      expect(target.name).to eq("New Name")
      expect(target.role).to eq("regular_user")
      expect(target.email).not_to eq("x@y.z")
    end

    it "no longer edits certifications (a sent list is ignored)" do
      create(:certification, :basic_training, user_id: target.id)
      patch admin_user_path(target), params: { user: { gender: "Male" }, certifications: %w[A B] }
      expect(response).to redirect_to(edit_admin_user_path(target))
      expect(target.certifications.reload.count).to eq(1)
    end

    it "a validation failure re-renders edit (422) and undoes the RFID assignment" do
      rfid = Rfid.create!(card_number: "card#{SecureRandom.hex(3)}")
      patch admin_user_path(target), params: { user: { gender: "Bogus", rfid: rfid.id } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(target.reload.gender).to eq("Male")
      expect(rfid.reload.user_id).to be_nil
    end

    it "is admin only: staff are refused and nothing changes" do
      login!(staff)
      patch admin_user_path(target), params: { user: { name: "Staff Edit" } }
      expect(target.reload.name).not_to eq("Staff Edit")
    end

    it "assigns an unset RFID card" do
      rfid = Rfid.create!(card_number: "card#{SecureRandom.hex(3)}")
      patch admin_user_path(target), params: { user: { gender: "Male", rfid: rfid.id } }
      expect(rfid.reload.user_id).to eq(target.id)
    end

    it "replaces the user's card by unlinking the old one, which stays as an unlinked row" do
      old = Rfid.create!(card_number: "old#{SecureRandom.hex(3)}", user: target)
      fresh = Rfid.create!(card_number: "new#{SecureRandom.hex(3)}")
      expect do
        patch admin_user_path(target), params: { user: { gender: "Male", rfid: fresh.id } }
      end.not_to change(Rfid, :count)
      expect(fresh.reload.user_id).to eq(target.id)
      expect(Rfid.find(old.id).user_id).to be_nil
    end

    it "keeps the old card's mac_address when the acting admin has no assigned space" do
      admin.update_columns(space_id: nil)
      old = Rfid.create!(card_number: "old#{SecureRandom.hex(3)}", user: target, mac_address: "aa:aa:aa:aa:aa:aa")
      fresh = Rfid.create!(card_number: "new#{SecureRandom.hex(3)}")
      patch admin_user_path(target), params: { user: { gender: "Male", rfid: fresh.id } }
      expect(old.reload.user_id).to be_nil
      expect(old.mac_address).to eq("aa:aa:aa:aa:aa:aa")
    end

    it "re-renders a refused assign with the submitted edits, unsaved, next to the reason" do
      holder = create(:user, :regular_user)
      taken = Rfid.create!(card_number: "taken#{SecureRandom.hex(3)}", user: holder)
      patch admin_user_path(target), params: { user: { name: "Edited Name", username: "typed_new_name", rfid: taken.id } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Edited Name")
      expect(response.body).to include("Editing user: #{target.username}")
      expect(response.body).to include('value="typed_new_name"')
      expect(response.body).not_to include("Editing user: typed_new_name")
      expect(target.reload.name).not_to eq("Edited Name")
    end

    it "refuses a card another user holds, keeps the old card and re-renders with the reason" do
      old = Rfid.create!(card_number: "old#{SecureRandom.hex(3)}", user: target)
      holder = create(:user, :regular_user)
      taken = Rfid.create!(card_number: "taken#{SecureRandom.hex(3)}", user: holder)
      patch admin_user_path(target), params: { user: { gender: "Female", rfid: taken.id } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash.now[:alert]).to eq("RFID card is already linked to another user")
      expect(target.reload.gender).to eq("Male")
      expect(old.reload.user_id).to eq(target.id)
      expect(taken.reload.user_id).to eq(holder.id)
    end
  end

  describe "PATCH /admin/users/:id/change_email", mutant_expression: "Admin::UsersController#change_email" do
    before do
      login!(admin)
      ActionMailer::Base.deliveries.clear
    end

    it "mails the user's own confirmation link to the new address, without changing the email yet" do
      old = target.email
      patch change_email_admin_user_path(target), params: { new_email: "New.Address@example.com", confirm_new_email: "new.address@example.com" }
      expect(response).to redirect_to(edit_admin_user_path(target))
      expect(flash[:notice]).to eq("A confirmation email has been sent to the new email")
      expect(target.reload.email).to eq(old)
      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to eq(["new.address@example.com"])
      body = (mail.html_part || mail).body.decoded
      token = body[/token=([^"&<\s]+)/, 1]
      expect(User.email_change_from_token(CGI.unescape(token.to_s))).to eq([target, "new.address@example.com"])
    end

    it "refuses an address another account uses" do
      other = create(:user, :regular_user)
      patch change_email_admin_user_path(target), params: { new_email: other.email.upcase, confirm_new_email: other.email }
      expect(flash[:alert]).to eq("This email is already used by a MakerRepo Account.")
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "refuses a malformed address before creating a token or sending anything, in either language" do
      %i[en fr].each do |locale|
        expect(MailedLink).not_to receive(:request)
        patch change_email_admin_user_path(target, locale: locale), params: { new_email: "not-an-address", confirm_new_email: "not-an-address" }
        expect(response).to redirect_to(edit_admin_user_path(target))
        expect(flash[:alert]).to eq(I18n.with_locale(locale) { User.email_shape_error("not-an-address") })
        expect(flash[:alert]).to be_present
        expect(flash[:alert]).not_to include("translation missing")
      end
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "refuses a confirmation that does not match" do
      patch change_email_admin_user_path(target), params: { new_email: "a@example.com", confirm_new_email: "b@example.com" }
      expect(flash[:alert]).to eq("This confirmation email isn't matching the new email")
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "is admin only" do
      login!(staff)
      patch change_email_admin_user_path(target), params: { new_email: "a@example.com", confirm_new_email: "a@example.com" }
      expect(ActionMailer::Base.deliveries).to be_empty
    end
  end

  describe "PATCH /admin/users/set_role",
    mutant_expression: ["Admin::UsersController#set_role",
                        "User.change_roles!", "User.change_roles_and_spaces!",
                        "User#change_role!", "User.guarding_last_admin!"] do
    before { login!(admin) }

    it "changes roles for several users, redirecting back (html)" do
      other = create(:user, :regular_user)
      patch set_role_admin_users_path,
            params: { role: "staff", user_ids: [target.id, other.id] },
            headers: { "HTTP_REFERER" => "http://www.example.com/admin/users/manage_roles" }
      expect(response).to redirect_to("http://www.example.com/admin/users/manage_roles")
      expect(target.reload.role).to eq("staff")
      expect(other.reload.role).to eq("staff")
    end

    it "changes the roles of any number of users in a constant number of queries" do
      change = lambda do |count|
        users = create_list(:user, count, :regular_user)
        selects_on("active_storage_attachments", "users") do
          patch set_role_admin_users_path, params: { role: "staff", user_ids: users.map(&:id) }
        end
      end
      change.call(1) # warm up
      few = change.call(2)
      many = change.call(5)

      expect(User.where(role: "staff").count).to be >= 8
      expect(many.size).to eq(few.size)
    end

    it "answers a script request like a form submit: the role changes and it redirects back" do
      patch set_role_admin_users_path(format: :js), params: { role: "staff", user_ids: [target.id] },
                                                    headers: { "HTTP_REFERER" => "http://www.example.com/admin/users/manage_roles" }, xhr: true

      expect(response).to redirect_to("http://www.example.com/admin/users/manage_roles")
      expect(target.reload.role).to eq("staff")
    end

    it "json: head 200" do
      patch set_role_admin_users_path, params: { role: "volunteer", user_ids: [target.id] }, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.body).to be_blank
      expect(target.reload.role).to eq("volunteer")
    end

    it "rejects roles outside the assignable list (silently, redirecting)" do
      patch set_role_admin_users_path, params: { role: "superuser", user_ids: [target.id] }
      expect(response).to redirect_to(root_path)
      expect(target.reload.role).to eq("regular_user")
    end

    it "ignores non-array user_ids" do
      patch set_role_admin_users_path, params: { role: "admin", user_ids: target.id.to_s }
      expect(target.reload.role).to eq("regular_user")
    end

    it "blocks demoting the last admin (HTML: redirect + alert)" do
      # set_role refuses a change that would leave no admin
      patch set_role_admin_users_path, params: { role: "regular_user", user_ids: [admin.id] }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You cannot remove the last admin.")
      expect(admin.reload.role).to eq("admin")
    end

    it "blocks demoting the last admin with a 422 JSON error (React app)" do
      patch set_role_admin_users_path, params: { role: "staff", user_ids: [admin.id, target.id] }.to_json,
                                       headers: { "Content-Type" => "application/json", "Accept" => "application/json" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)["error"]).to eq("You cannot remove the last admin.")
      expect(admin.reload.role).to eq("admin")
      expect(target.reload.role).to eq("regular_user")
    end

    it "does not count a locked admin as remaining (the only usable admin cannot demote themselves)" do
      # the guard counts only admins who can sign in
      create(:user, :admin, locked: true, locked_until: 99.years.from_now)
      patch set_role_admin_users_path, params: { role: "regular_user", user_ids: [admin.id] }
      expect(flash[:alert]).to eq("You cannot remove the last admin.")
      expect(admin.reload.role).to eq("admin")
    end

    it "counts an admin with NULL locked as remaining" do
      # `locked` is nullable; an expired lockout is cleared at next login
      create(:user, :admin).update_columns(locked: nil)
      patch set_role_admin_users_path, params: { role: "regular_user", user_ids: [admin.id] }
      expect(admin.reload.role).to eq("regular_user")
    end

    it "counts an admin whose temporary lockout has expired as remaining" do
      create(:user, :admin, locked: true, locked_until: 1.hour.ago)
      patch set_role_admin_users_path, params: { role: "regular_user", user_ids: [admin.id] }
      expect(admin.reload.role).to eq("regular_user")
    end

    it "lets an admin demote themselves when another admin remains" do
      create(:user, :admin)
      patch set_role_admin_users_path, params: { role: "regular_user", user_ids: [admin.id] }
      expect(admin.reload.role).to eq("regular_user")
    end

    it "still lets an admin promote and keeps the admin when role is admin" do
      patch set_role_admin_users_path, params: { role: "admin", user_ids: [admin.id, target.id] }
      expect(target.reload.role).to eq("admin")
    end

    it "does not touch soft-deleted users (default scope)" do
      gone = create(:user, :regular_user, deleted: true)
      patch set_role_admin_users_path, params: { role: "admin", user_ids: [gone.id] }
      expect(User.unscoped.find(gone.id).role).to eq("regular_user")
    end

    it "syncs staff spaces for staff users only" do
      space = create(:space)
      s = create(:user, :staff)
      patch set_role_admin_users_path,
            params: { role: "staff", user_ids: [], spaces: { s.id.to_s => [space.id], target.id.to_s => [space.id] } }
      expect(s.staff_spaces.pluck(:space_id)).to eq([space.id])
      expect(target.staff_spaces).to be_empty
      expect(flash[:notice]).to eq("Successfully changed spaces for the user(s).")
    end

    it "sets every selected staff member's spaces in one request and answers with a redirect" do
      spaces = create_list(:space, 3)
      first = create(:user, :staff)
      second = create(:user, :staff)
      StaffSpace.create!(user: second, space: spaces[0])
      patch set_role_admin_users_path,
            params: { user_ids: [],
                      spaces: { first.id.to_s => [spaces[0].id, spaces[1].id], second.id.to_s => [spaces[2].id] } }
      expect(first.staff_spaces.pluck(:space_id)).to contain_exactly(spaces[0].id, spaces[1].id)
      expect(second.staff_spaces.pluck(:space_id)).to eq([spaces[2].id])
      expect(response).to have_http_status(:redirect)
      expect(flash[:notice]).to eq("Successfully changed spaces for the user(s).")
    end

    it "answers a JSON request with 200 and no body once every space is set" do
      space = create(:space)
      first = create(:user, :staff)
      second = create(:user, :staff)
      patch set_role_admin_users_path,
            params: { spaces: { first.id.to_s => [space.id], second.id.to_s => [space.id] } }, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.body).to be_empty
      expect([first, second].map { |u| u.staff_spaces.pluck(:space_id) }).to eq([[space.id], [space.id]])
    end

    context "when one staff member's spaces cannot be set" do
      let(:space) { create(:space) }
      let(:kept) { create(:space) }
      let(:first) { create(:user, :staff, name: "First Staff") }
      let(:second) { create(:user, :staff, name: "Second Staff") }
      let(:missing_id) { Space.maximum(:id).to_i + 1000 }
      let(:spaces_param) { { first.id.to_s => [space.id], second.id.to_s => [space.id, missing_id] } }

      before { StaffSpace.create!(user: first, space: kept) }

      it "changes nobody's spaces and tells the admin which user failed" do
        patch set_role_admin_users_path, params: { spaces: spaces_param }
        expect(first.staff_spaces.pluck(:space_id)).to eq([kept.id])
        expect(second.staff_spaces).to be_empty
        expect(response).to have_http_status(:redirect)
        expect(flash[:alert]).to include("Second Staff")
        expect(flash[:notice]).to be_nil
      end

      it "answers a JSON request with 422 and the same message" do
        patch set_role_admin_users_path, params: { spaces: spaces_param }, as: :json
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["error"]).to include("Second Staff")
        expect(first.staff_spaces.pluck(:space_id)).to eq([kept.id])
      end

      context "in the same request as a role change" do
        let(:demoted) { create(:user, :staff) }
        let(:disconnected) { [] }

        before do
          # The websocket server is outside the database: record which connections a demotion would close.
          allow(ActionCable.server.remote_connections).to receive(:where) do |current_user:|
            double("remote").tap { |r| allow(r).to receive(:disconnect) { disconnected << current_user } }
          end
        end

        it "leaves the role as it was and closes no connection" do
          patch set_role_admin_users_path,
                params: { role: "regular_user", user_ids: [demoted.id], spaces: spaces_param }
          expect(demoted.reload.role).to eq("staff")
          expect(disconnected).to be_empty
          expect(flash[:alert]).to include("Second Staff")
        end

        it "saves the role and the spaces together, and closes the demoted user's connection after the commit" do
          patch set_role_admin_users_path,
                params: { role: "regular_user", user_ids: [demoted.id], spaces: { first.id.to_s => [space.id] } }
          expect(demoted.reload.role).to eq("regular_user")
          expect(first.staff_spaces.pluck(:space_id)).to eq([space.id])
          expect(disconnected).to eq([demoted])
        end
      end
    end

    it "keeps spaces when a staff user is demoted (staff_spaces untouched)" do
      space = create(:space)
      s = create(:user, :staff)
      StaffSpace.create!(user: s, space: space)
      patch set_role_admin_users_path, params: { role: "regular_user", user_ids: [s.id] }
      expect(s.reload.role).to eq("regular_user")
      expect(s.staff_spaces.count).to eq(1)
    end
  end

  describe "DELETE /admin/users/delete_user (soft delete)",
    mutant_expression: ["Admin::UsersController#delete_user",
                        "User.delete_account!", "User.guarding_last_admin!"] do
    before { login!(admin) }

    it "refuses an admin who was demoted after the request was authorised" do
      other_admin = create(:user, :admin)
      allow(User).to receive(:serialising_account_deletion).and_wrap_original do |original, &block|
        User.where(id: admin.id).update_all(role: "regular_user")
        original.call(&block)
      end

      delete delete_user_admin_users_path, params: { id: target.id, password: password }

      expect(response).to redirect_to(user_path(target.username))
      expect(flash[:alert]).to eq("Only admins can delete accounts.")
      expect(target.reload.deleted).to be(false)
      expect(other_admin.reload.deleted).to be(false)
    end

    it "requires the admin's own password" do
      delete delete_user_admin_users_path, params: { id: target.id, password: "wrong" }
      expect(response).to redirect_to(user_path(target.username))
      expect(flash[:alert]).to eq("Invalid password!")
      expect(target.reload.deleted).to be(false)
    end

    # The admin's re-typed password is counted in the same budget as change_password / change_email (ReauthThrottle):
    # five wrong guesses are answered normally, the sixth ends every credential without checking the password.
    it "counts wrong passwords in the re-authentication budget and signs the admin out once it is exhausted" do
      before = admin.reload.token_version
      ReauthThrottle::REAUTH_MAX_ATTEMPTS.times do
        delete delete_user_admin_users_path, params: { id: target.id, password: "wrong" }
        expect(flash[:alert]).to eq("Invalid password!")
      end
      expect(RateLimitCounter.find_by!(key: "reauth/#{admin.id}/#{before}").count).to eq(ReauthThrottle::REAUTH_MAX_ATTEMPTS)

      expect_any_instance_of(User).not_to receive(:authenticate_password)
      delete delete_user_admin_users_path, params: { id: target.id, password: password }

      expect(response).to redirect_to(login_path)
      expect(flash[:alert]).to eq(ReauthThrottle::REAUTH_LIMIT_ALERT)
      expect(admin.reload.token_version).to eq(before + 1)
      expect(target.reload.deleted).to be(false)
    end

    it "clears the count after a correct password" do
      key = "reauth/#{admin.id}/#{admin.reload.token_version}"
      2.times { delete delete_user_admin_users_path, params: { id: target.id, password: "wrong" } }
      expect(RateLimitCounter.find_by!(key: key).count).to eq(2)
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      expect(RateLimitCounter.exists?(key)).to be(false)
    end

    it "soft-deletes: hides the user and their repositories and keeps every lab session and certification" do
      repo = create(:repository, owner: target)
      repo.users << target
      space = create(:space)
      open_session = create(:lab_session, user_id: target.id, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      past_out = 2.days.ago + 1.hour
      past_session = create(:lab_session, user_id: target.id, space: space, sign_in_time: 2.days.ago, sign_out_time: past_out)
      bystander = create(:lab_session, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      cert = create(:certification, :basic_training, user_id: target.id)
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("User flagged as deleted")
      expect(User.find_by(id: target.id)).to be_nil
      gone = User.unscoped.find(target.id)
      expect(gone.deleted).to be(true)
      expect(Repository.unscoped.find(repo.id).deleted).to be(true)
      expect(LabSession.where(user_id: target.id).pluck(:id)).to contain_exactly(open_session.id, past_session.id)
      expect(Certification.where(user_id: target.id).pluck(:id)).to eq([cert.id])
      expect(past_session.reload.sign_out_time).to be_within(1.second).of(past_out)
      expect(LabSession.where(id: bystander.id)).to exist
    end

    describe "repositories the user owns" do
      let(:partner) { create(:user, :regular_user) }

      it "passes to the member with the lowest id and stays visible" do
        later = create(:user, :regular_user)
        repo = create(:repository, owner: target)
        repo.users << [target, later, partner]
        delete delete_user_admin_users_path, params: { id: target.id, password: password }
        kept = Repository.find(repo.id)
        expect(kept.user_id).to eq([later, partner].map(&:id).min)
        expect(kept.editable_by?(partner)).to be(true)
        expect(kept.deleted).to be(false)
        expect(kept.users).not_to include(target)
        expect(Repository.unscoped.find(repo.id).users.unscope(where: :deleted)).to include(target)
      end

      it "never picks a deleted member as the new owner" do
        gone = create(:user, :regular_user)
        gone.update_columns(deleted: true)
        repo = create(:repository, owner: target)
        repo.users.push(target)
        ActiveRecord::Base.connection.execute("INSERT INTO repositories_users (repository_id, user_id) VALUES (#{repo.id}, #{gone.id})")
        repo.users << partner
        delete delete_user_admin_users_path, params: { id: target.id, password: password }
        expect(Repository.find(repo.id).user_id).to eq(partner.id)
      end

      it "hides the repository when no other member is left, including when the only other member is deleted" do
        alone = create(:repository, owner: target)
        alone.users << target
        gone = create(:user, :regular_user)
        gone.update_columns(deleted: true)
        shared = create(:repository, owner: target)
        shared.users << target
        ActiveRecord::Base.connection.execute("INSERT INTO repositories_users (repository_id, user_id) VALUES (#{shared.id}, #{gone.id})")
        delete delete_user_admin_users_path, params: { id: target.id, password: password }
        expect(Repository.find_by(id: [alone.id, shared.id])).to be_nil
        expect(Repository.unscoped.where(id: [alone.id, shared.id]).pluck(:deleted)).to eq([true, true])
      end

      it "skips a member who already owns a repository with the same title, and takes the next one" do
        later = create(:user, :regular_user)
        repo = create(:repository, owner: target, title: "Same Title")
        repo.users << [target, partner, later]
        create(:repository, owner: partner, title: "Same Title")
        delete delete_user_admin_users_path, params: { id: target.id, password: password }
        expect(Repository.find(repo.id)).to have_attributes(user_id: later.id, deleted: false)
      end

      it "hides the repository when every other member already owns one with the same title" do
        repo = create(:repository, owner: target, title: "Same Title")
        repo.users << [target, partner]
        create(:repository, owner: partner, title: "Same Title")
        delete delete_user_admin_users_path, params: { id: target.id, password: password }
        expect(Repository.unscoped.find(repo.id)).to have_attributes(user_id: target.id, deleted: true)
      end

      it "is not blocked by an ownerless repository with the same title" do
        repo = create(:repository, owner: target, title: "Same Title")
        repo.users << [target, partner]
        create(:repository, owner: partner, title: "Other Title").update_columns(user_id: nil, title: "Same Title")
        delete delete_user_admin_users_path, params: { id: target.id, password: password }
        expect(Repository.find(repo.id)).to have_attributes(user_id: partner.id, deleted: false)
      end

      it "counts a hidden repository of the member with the same title as a conflict" do
        repo = create(:repository, owner: target, title: "Same Title")
        repo.users << [target, partner]
        create(:repository, owner: partner, title: "Same Title").update_columns(deleted: true)
        delete delete_user_admin_users_path, params: { id: target.id, password: password }
        expect(Repository.unscoped.find(repo.id)).to have_attributes(user_id: target.id, deleted: true)
      end

      context "with zips in the download cache" do
        include_context "own zip cache folder"

        it "leaves the cached zip alone when the deletion is rolled back" do
          repo = create(:repository, owner: target)
          repo.users << [target, partner]
          File.write(repo.zip_path, "zip")
          User.transaction do
            Repository.release_owned_by!(target)
            raise ActiveRecord::Rollback
          end
          expect(File.exist?(repo.zip_path)).to be(true)
        end

        it "moves updated_at and drops the cached zip when it hands over or hides" do
          handed = create(:repository, owner: target)
          handed.users << [target, partner]
          hidden = create(:repository, owner: target)
          hidden.users << target
          old = 1.day.ago.change(usec: 0)
          Repository.unscoped.where(id: [handed.id, hidden.id]).update_all(updated_at: old)
          [handed, hidden].each { |repo| File.write(repo.zip_path, "zip") }
          delete delete_user_admin_users_path, params: { id: target.id, password: password }
          [handed, hidden].each do |repo|
            expect(Repository.unscoped.find(repo.id).updated_at).to be > old
            expect(File.exist?(repo.zip_path)).to be(false)
          end
        end
      end

      it "skips deactivated and locked members" do
        deactivated = create(:user, :regular_user)
        locked = create(:user, :regular_user)
        deactivated.deactivate!
        locked.update_columns(locked: true)
        repo = create(:repository, owner: target)
        repo.users << [target, deactivated, locked, partner]
        delete delete_user_admin_users_path, params: { id: target.id, password: password }
        expect(Repository.find(repo.id).user_id).to eq(partner.id)
      end

      it "hides the repository when the only other members cannot sign in" do
        locked = create(:user, :regular_user)
        locked.update_columns(locked: true)
        repo = create(:repository, owner: target)
        repo.users << [target, locked]
        delete delete_user_admin_users_path, params: { id: target.id, password: password }
        expect(Repository.unscoped.find(repo.id).deleted).to be(true)
      end

      it "leaves a repository the user only collaborates on, and its owner, as it was" do
        other_owner = create(:user, :regular_user)
        repo = create(:repository, owner: other_owner)
        repo.users << [other_owner, target]
        delete delete_user_admin_users_path, params: { id: target.id, password: password }
        expect(Repository.find(repo.id)).to have_attributes(user_id: other_owner.id, deleted: false)
        expect(repo.reload.users).to contain_exactly(other_owner)
      end
    end

    it "ends the deleted user's open lab session now, so they are not listed as in the space" do
      space = create(:space)
      open_session = create(:lab_session, user_id: target.id, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      bystander = create(:lab_session, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      deleted_at = whole_second_now
      travel_to(deleted_at) { delete delete_user_admin_users_path, params: { id: target.id, password: password } }
      expect(open_session.reload.sign_out_time).to eq(deleted_at)
      expect(bystander.reload.sign_out_time).to be > Time.zone.now
      expect(space.signed_in_users).to eq([bystander.user])
    end

    it "keeps the deleted user's history readable through its records" do
      cert = create(:certification, :basic_training, user_id: target.id)
      session = create(:lab_session, user_id: target.id, space: create(:space), sign_in_time: 2.days.ago, sign_out_time: 2.days.ago + 1.hour)
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      expect(Certification.find(cert.id).user).to eq(User.unscoped.find(target.id))
      expect(LabSession.find(session.id).user).to eq(User.unscoped.find(target.id))
      expect(LabSession.joins(:user).where(id: session.id)).to exist
    end

    it "the deleted user can no longer log in or be found by username/email" do
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      expect(User.username_or_email(target.username)).to be_nil
      expect(User.find_by_username(target.username)).to be_nil
      expect(User.unscoped.find_by_username(target.username)).to be_a(User)
      guest = open_session
      guest.post login_authentication_path, params: { username_email: target.username, password: password }
      expect(guest.response).to have_http_status(:unprocessable_content)
      expect(guest.flash[:alert]).to eq("Incorrect username, email or password.")
    end

    it "keeps the row, so the username and email stay reserved" do
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      dup = build(:user, :regular_user, username: target.username, email: target.email)
      # the uniqueness validators use unscoped queries, so soft-deleted rows still reserve the name
      expect(dup.valid?).to be(false)
      expect(dup.errors.attribute_names).to include(:username, :email)
      expect { dup.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "a deleted id 404s the second time" do
      2.times { delete delete_user_admin_users_path, params: { id: target.id, password: password } }
      expect(response).to have_http_status(:not_found)
    end

    it "refuses to delete the last admin (even themselves)" do
      # the last admin cannot be soft-deleted
      delete delete_user_admin_users_path, params: { id: admin.id, password: password }
      expect(response).to redirect_to(user_path(admin.username))
      expect(flash[:alert]).to eq("You cannot remove the last admin.")
      expect(User.unscoped.find(admin.id).deleted).to be(false)
    end

    it "does not count a locked admin as remaining when deleting" do
      # the guard counts only admins who can sign in
      create(:user, :admin, locked: true, locked_until: 99.years.from_now)
      delete delete_user_admin_users_path, params: { id: admin.id, password: password }
      expect(flash[:alert]).to eq("You cannot remove the last admin.")
      expect(User.unscoped.find(admin.id).deleted).to be(false)
    end

    it "lets an admin delete themselves when another admin remains" do
      create(:user, :admin)
      delete delete_user_admin_users_path, params: { id: admin.id, password: password }
      expect(User.unscoped.find(admin.id).deleted).to be(true)
    end

    it "ends the lingering session of the deleted user on its next request" do
      # was a 404 for the lingering session; session_user now signs it out
      other_session = open_session
      other_session.post login_authentication_path, params: { username_email: target.username, password: password }
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      other_session.get settings_profile_path
      expect(other_session.response).to have_http_status(:found)
      expect(other_session.response.location).to include("/login")
    end
  end

  describe "PATCH /admin/users/restore_user",
    mutant_expression: ["Admin::UsersController#restore_user",
                        "User.restore_account!", "User#restore!"] do
    before { login!(admin) }

    it "restores a soft-deleted user and their repositories" do
      target.update_columns(deleted: true)
      patch restore_user_admin_users_path, params: { id: target.id }
      expect(response).to redirect_to(user_path(target.username))
      expect(flash[:notice]).to eq("User restored!")
      expect(User.find(target.id).deleted).to be(false)
    end

    it "restores the user's repositories hidden by the deletion" do
      repo = create(:repository, owner: target)
      repo.users << target
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      expect(Repository.unscoped.find(repo.id).deleted).to be(true)
      patch restore_user_admin_users_path, params: { id: target.id }
      expect(Repository.unscoped.find(repo.id).deleted).to be(false)
      expect(Repository.find_by(id: repo.id)).to eq(repo)
    end

    it "keeps a repository the user deleted before the account was deleted hidden" do
      repo = create(:repository, owner: target)
      repo.users << target
      repo.hide!(by: repo.owner)
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      patch restore_user_admin_users_path, params: { id: target.id }
      expect(Repository.unscoped.find(repo.id)).to have_attributes(deleted: true, hidden_reason: "user_deleted")
    end

    it "keeps a repository an admin deleted before the account was deleted hidden" do
      repo = create(:repository, owner: target)
      repo.users << target
      repo.hide!(by: create(:user, :admin))
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      patch restore_user_admin_users_path, params: { id: target.id }
      expect(Repository.unscoped.find(repo.id)).to have_attributes(deleted: true, hidden_reason: "admin_deleted")
    end

    it "keeps a repository hidden before the reason was recorded hidden, and its reputation unchanged" do
      repo = create(:repository, owner: target)
      repo.users << target
      repo.update_columns(deleted: true)
      target.update!(reputation: 40)
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      patch restore_user_admin_users_path, params: { id: target.id }
      expect(Repository.unscoped.find(repo.id)).to have_attributes(deleted: true, hidden_reason: nil)
      expect(target.reload.reputation).to eq(40)
    end

    it "brings back only the repositories the account deletion hid, clearing their reason, with no reputation change" do
      kept = create(:repository, owner: target, title: "Hidden by account")
      kept.users << target
      gone = create(:repository, owner: target, title: "Deleted by user")
      gone.users << target
      gone.hide!(by: gone.owner)
      target.update!(reputation: 40)
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      expect(Repository.unscoped.find(kept.id)).to have_attributes(deleted: true, hidden_reason: "account_deleted")
      patch restore_user_admin_users_path, params: { id: target.id }
      expect(Repository.unscoped.find(kept.id)).to have_attributes(deleted: false, hidden_reason: nil)
      expect(Repository.unscoped.find(gone.id).deleted).to be(true)
      expect(target.reload.reputation).to eq(40)
    end

    it "does not undo a handover: the repository stays with its new owner and the old owner is a member again" do
      partner = create(:user, :regular_user)
      repo = create(:repository, owner: target)
      repo.users << [target, partner]
      hidden = create(:repository, owner: target)
      hidden.users << target
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      patch restore_user_admin_users_path, params: { id: target.id }
      expect(Repository.find(repo.id).user_id).to eq(partner.id)
      expect(Repository.find(repo.id).users).to include(target, partner)
      expect(Repository.unscoped.find(hidden.id)).to have_attributes(user_id: target.id, deleted: false)
    end

    it "leaves another user's hidden repositories hidden" do
      other_repo = create(:repository)
      other_repo.update_columns(deleted: true)
      patch restore_user_admin_users_path, params: { id: target.id }
      expect(Repository.unscoped.find(other_repo.id).deleted).to be(true)
    end

    it "finds the lab sessions and certifications intact after delete and still intact after restore" do
      space = create(:space)
      session = create(:lab_session, user_id: target.id, space: space, sign_in_time: 2.days.ago, sign_out_time: 2.days.ago + 1.hour)
      cert = create(:certification, :basic_training, user_id: target.id)
      delete delete_user_admin_users_path, params: { id: target.id, password: password }
      expect(LabSession.where(user_id: target.id).pluck(:id)).to eq([session.id])
      expect(Certification.where(user_id: target.id).pluck(:id)).to eq([cert.id])
      patch restore_user_admin_users_path, params: { id: target.id }
      expect(User.find(target.id).deleted).to be(false)
      expect(LabSession.where(user_id: target.id).pluck(:id)).to eq([session.id])
      expect(Certification.where(user_id: target.id).pluck(:id)).to eq([cert.id])
      expect(User.find(target.id).certifications.pluck(:id)).to eq([cert.id])
    end

    it "restoring a never-deleted user is a no-op success" do
      patch restore_user_admin_users_path, params: { id: target.id }
      expect(flash[:notice]).to eq("User restored!")
    end

    it "unknown id: 404" do
      patch restore_user_admin_users_path, params: { id: 0 }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "PUT /admin/users/toggle_lock_user", mutant_expression: ["Admin::UsersController#toggle_lock_user",
                        "Admin::UsersController#toggle_user_lock_status"] do
    before { login!(admin) }

    it "locks for 99 years with 5 attempts, then unlocks" do
      put toggle_lock_user_admin_users_path, params: { id: target.id }
      expect(response).to redirect_to(user_path(target.username))
      expect(flash[:notice]).to eq("User locked!")
      target.reload
      expect(target.locked).to be(true)
      expect(target.auth_attempts).to eq(5)
      expect(target.locked_until).to be > 90.years.from_now
      post login_authentication_path, params: { username_email: target.username, password: password }
      expect(flash[:alert]).to include("locked")
      put toggle_lock_user_admin_users_path, params: { id: target.id }
      expect(flash[:notice]).to eq("User unlocked!")
      target.reload
      expect(target.locked).to be(false)
      expect(target.auth_attempts).to eq(0)
      expect(target.locked_until).to be_nil
    end
  end

  describe "PUT /admin/users/toggle_lock_user deciding under the lock",
    mutant_expression: ["Admin::UsersController#toggle_lock_user",
                        "Admin::UsersController#toggle_user_lock_status"] do
    before { login!(admin) }

    it "decides lock vs unlock from the row as it is under the guard, not from the earlier read" do
      expect(target.reload.locked).to be_falsey
      # another admin's lock lands after the controller read the (unlocked) row and before the guarded block
      allow(User).to receive(:guarding_last_admin!).and_wrap_original do |original, *args, **kwargs, &block|
        User.where(id: target.id).update_all(locked: true, locked_until: 99.years.from_now, auth_attempts: User::MAX_AUTH_ATTEMPTS)
        original.call(*args, **kwargs, &block)
      end
      put toggle_lock_user_admin_users_path, params: { id: target.id }
      expect(flash[:notice]).to eq("User unlocked!")
      expect(target.reload.locked).to be(false)
    end
  end

  describe "PUT /admin/users/toggle_lock_user and token_version",
    mutant_expression: ["Admin::UsersController#toggle_lock_user",
                        "Admin::UsersController#toggle_user_lock_status"] do
    before { login!(admin) }

    it "bumps the target's token_version when locking, not when unlocking" do
      # an admin lock permanently ends existing sessions and JWTs
      expect { put toggle_lock_user_admin_users_path, params: { id: target.id } }
        .to change { target.reload.token_version }.by(1)
      expect { put toggle_lock_user_admin_users_path, params: { id: target.id } }
        .not_to(change { target.reload.token_version })
    end
  end

  describe "PUT /admin/users/toggle_lock_user on a legacy-invalid user",
    mutant_expression: ["Admin::UsersController#toggle_lock_user",
                        "Admin::UsersController#toggle_user_lock_status"] do
    before { login!(admin) }

    it "locks (token_version bumped, sessions and JWTs dead) and unlocks without validating the row" do
      # the lock was written with save!, which raised (500) for a row invalid for an unrelated legacy reason
      target.update_columns(username: "old_user_name_longer_than_20", gender: "stale value")
      expect(target.reload).not_to be_valid
      token = target.token
      victim = open_session
      victim.post login_authentication_path, params: { username_email: target.username, password: password }
      victim.get check_signed_in_path
      expect(JSON.parse(victim.response.body)["signed_in"]).to eq("true")

      put toggle_lock_user_admin_users_path, params: { id: target.id }
      expect(response).to redirect_to(user_path(target.username))
      expect(flash[:notice]).to eq("User locked!")
      target.reload
      expect(target.locked).to be(true)
      expect(target.locked_until).to be > 90.years.from_now
      expect(target.token_version).to eq(1)
      victim.get check_signed_in_path
      expect(JSON.parse(victim.response.body)["signed_in"]).to eq("false")
      expect(JwtAuthenticator.user_for("Bearer #{token}")).to be_nil

      put toggle_lock_user_admin_users_path, params: { id: target.id }
      expect(flash[:notice]).to eq("User unlocked!")
      target.reload
      expect(target.locked).to be(false)
      expect(target.locked_until).to be_nil
      expect(target.auth_attempts).to eq(0)
      expect(target.token_version).to eq(1)
    end
  end

  describe "PUT /admin/users/toggle_lock_user last-admin guard",
    mutant_expression: ["Admin::UsersController#toggle_lock_user",
                        "Admin::UsersController#toggle_user_lock_status", "User.guarding_last_admin!"] do
    before { login!(admin) }

    # locking cannot remove the last usable admin
    it "refuses to lock the only usable admin" do
      put toggle_lock_user_admin_users_path, params: { id: admin.id }
      expect(response).to redirect_to(user_path(admin.username))
      expect(flash[:alert]).to eq("You cannot lock the last admin.")
      expect(admin.reload.locked).to be(false)
    end

    it "refuses to lock the acting admin when every other admin is locked" do
      # (a locked admin can no longer be the acting session: locked sessions end on the next request)
      other = create(:user, :admin, locked: true, locked_until: 99.years.from_now)
      put toggle_lock_user_admin_users_path, params: { id: admin.id }
      expect(flash[:alert]).to eq("You cannot lock the last admin.")
      expect(admin.reload.locked).to be(false)
      expect(other.reload.locked).to be(true)
    end

    it "locks an admin when another usable admin remains" do
      other = create(:user, :admin)
      put toggle_lock_user_admin_users_path, params: { id: other.id }
      expect(flash[:notice]).to eq("User locked!")
      expect(other.reload.locked).to be(true)
    end

    it "always allows unlocking an admin" do
      other = create(:user, :admin, locked: true, locked_until: 99.years.from_now)
      put toggle_lock_user_admin_users_path, params: { id: other.id }
      expect(flash[:notice]).to eq("User unlocked!")
    end
  end

  describe "PUT /admin/users/toggle_lock_user with the state the button names",
    mutant_expression: ["Admin::UsersController#toggle_lock_user",
                        "Admin::UsersController#toggle_user_lock_status"] do
    before { login!(admin) }

    def press(user, locked)
      put toggle_lock_user_admin_users_path, params: { id: user.id, locked: locked }
    end

    # What the change history holds about the account, by the admin who pressed.
    def recorded(user)
      AdminChange.where(subject_id: user.id, actor_id: admin.id).pluck(:action).sort
    end

    def sent_by_the_button(user)
      get user_path(user.username)
      form = Nokogiri::HTML(response.body).at_css("form[action='#{toggle_lock_user_admin_users_path(id: user)}']")
      form.at_css("input[name='locked']")&.[]("value")
    end

    it "keeps an account locked, or unlocked, however often the same press is sent" do
      2.times { press(target, "true") }
      expect(flash[:notice]).to eq("User locked!")
      expect(target.reload.locked).to be(true)
      expect(recorded(target)).to eq(["account_locked"])

      2.times { press(target, "false") }
      expect(flash[:notice]).to eq("User unlocked!")
      expect(target.reload.locked).to be(false)
      expect(recorded(target)).to eq(%w[account_locked account_unlocked])
    end

    it "sends the state the button names" do
      expect(sent_by_the_button(target)).to eq("true")
      target.update_columns(locked: true, locked_until: 99.years.from_now)
      expect(sent_by_the_button(target)).to eq("false")
    end

    it "turns a lock by failed sign-ins into an admin lock when the page still said lock" do
      target.update_columns(locked: true, locked_until: 5.minutes.from_now)
      press(target, "true")

      expect(target.reload.locked_until).to be > 90.years.from_now
      expect(recorded(target)).to eq(["account_locked"])
    end

    it "refuses to lock the only usable admin, and never refuses an unlock" do
      press(admin, "false")
      expect(flash[:notice]).to eq("User unlocked!")

      press(admin, "true")
      expect(flash[:alert]).to eq("You cannot lock the last admin.")
      expect(admin.reload.locked).to be(false)
    end
  end

  describe "PATCH /admin/users/rename_user", mutant_expression: "Admin::UsersController#rename_user" do
    before { login!(admin) }

    it "renames" do
      patch rename_user_admin_users_path, params: { id: target.id, rename: "newhandle" }
      expect(response).to redirect_to(user_path("newhandle"))
      expect(flash[:notice]).to eq("User renamed successfully")
      expect(target.reload.username).to eq("newhandle")
    end

    it "blank rename: alert" do
      patch rename_user_admin_users_path, params: { id: target.id }
      expect(response).to redirect_to(user_path(target.username))
      expect(flash[:alert]).to eq("No username provided")
    end

    it "opens the invalid username message in French for a French request" do
      patch rename_user_admin_users_path(locale: "fr"), params: { id: target.id, rename: "bad name!" }
      expect(flash[:alert]).to start_with("Nom d'utilisateur invalide :")
    end

    it "invalid or taken username: alert and unchanged" do
      old = target.username
      patch rename_user_admin_users_path, params: { id: target.id, rename: "bad name!" }
      expect(flash[:alert]).to start_with("Username invalid:")
      expect(target.reload.username).to eq(old)
      patch rename_user_admin_users_path, params: { id: target.id, rename: regular.username }
      expect(flash[:alert]).to start_with("Username invalid:")
    end
  end

  describe "DELETE /admin/users/delete_repository", mutant_expression: "Admin::UsersController#delete_repository" do
    before { login!(admin) }

    it "hides any repository, keeps its rows, and redirects to root" do
      repo = create(:repository)
      create(:comment, repository: repo)
      delete delete_repository_admin_users_path, params: { id: repo.id }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("Repository Deleted!")
      expect(Repository.exists?(repo.id)).to be(false)
      expect(Repository.unscoped.find(repo.id)).to have_attributes(deleted: true, hidden_reason: "admin_deleted")
      expect(Comment.where(repository_id: repo.id).count).to eq(1)
    end

    it "drops the cached zip of the deleted repository" do
      cache_dir = Pathname(Dir.mktmpdir("repository_zips"))
      allow(Repository::ZipCache).to receive(:directory).and_return(cache_dir)
      repo = create(:repository)
      FileUtils.touch(repo.zip_path)
      delete delete_repository_admin_users_path, params: { id: repo.id }
      expect(File.exist?(repo.zip_path)).to be(false)
    ensure
      FileUtils.rm_rf(cache_dir.to_s)
    end

    it "unknown id: 404" do
      delete delete_repository_admin_users_path, params: { id: 0 }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "volunteer role" do
    it "the volunteer role has no extra admin access" do
      login!(volunteer)
      get admin_users_path
      expect_bounced
    end
  end
end

RSpec.describe "Admin user changes on a legacy-invalid user",
  type: :request,
  mutant_expression: "Admin::UsersController*" do
  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin) }
  let!(:target) { create(:user, :staff) }
  let(:disconnected) { [] }

  before do
    block_external_http!
    allow(ActionCable.server.remote_connections).to receive(:where) do |current_user:|
      double("remote").tap { |r| allow(r).to receive(:disconnect) { disconnected << current_user } }
    end
    post login_authentication_path, params: { username_email: admin.username, password: password }
    target.update_columns(username: "old_user_name_longer_than_20", gender: "stale value")
    expect(target.reload).not_to be_valid
  end

  it "demotes (one disconnect, role stored)" do
    patch set_role_admin_users_path, params: { role: "regular_user", user_ids: [target.id] }
    expect(target.reload.role).to eq("regular_user")
    expect(disconnected).to eq([target])
  end

  it "does not disconnect on a promotion of an invalid row" do
    patch set_role_admin_users_path, params: { role: "admin", user_ids: [target.id] }
    expect(target.reload.role).to eq("admin")
    expect(disconnected).to be_empty
  end

  it "soft-deletes (one disconnect, session and JWT dead) and restores" do
    token = target.token
    victim = open_session
    victim.post login_authentication_path, params: { username_email: target.username, password: password }
    victim.get check_signed_in_path
    expect(JSON.parse(victim.response.body)["signed_in"]).to eq("true")

    delete delete_user_admin_users_path, params: { id: target.id, password: password }
    expect(response).to redirect_to(root_path)
    expect(flash[:notice]).to eq("User flagged as deleted")
    expect(User.unscoped.find(target.id).deleted).to be(true)
    expect(disconnected).to eq([target])
    victim.get check_signed_in_path
    expect(JSON.parse(victim.response.body)["signed_in"]).to eq("false")
    expect(JwtAuthenticator.user_for("Bearer #{token}")).to be_nil

    patch restore_user_admin_users_path, params: { id: target.id }
    expect(flash[:notice]).to eq("User restored!")
    expect(User.unscoped.find(target.id).deleted).to be(false)
    expect(disconnected).to eq([target])
  end
end

RSpec.describe "Bulk role change atomicity", type: :request, mutant_expression: "Admin::UsersController*" do
  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin) }

  before do
    block_external_http!
    post login_authentication_path, params: { username_email: admin.username, password: password }
  end

  it "leaves every role unchanged when the second user's write raises" do
    a = create(:user, :staff)
    b = create(:user, :staff)
    calls = 0
    allow_any_instance_of(User).to receive(:change_role!).and_wrap_original do |m, *args, **kwargs|
      calls += 1
      raise ActiveRecord::StatementInvalid, "boom" if calls == 2
      m.call(*args, **kwargs)
    end
    begin
      patch set_role_admin_users_path, params: { role: "regular_user", user_ids: [a.id, b.id] }
    rescue ActiveRecord::StatementInvalid
      nil
    end
    expect(calls).to eq(2)
    expect([a.reload.role, b.reload.role]).to eq(%w[staff staff])
  end
end

RSpec.describe "Soft delete revokes sessions for good", type: :request, mutant_expression: "Admin::UsersController*" do
  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin) }
  let!(:target) { create(:user, :regular_user) }

  before do
    block_external_http!
    post login_authentication_path, params: { username_email: admin.username, password: password }
  end

  it "keeps pre-delete sessions and JWTs dead after restore, while a fresh login works" do
    token = target.token
    victim = open_session
    victim.post login_authentication_path, params: { username_email: target.username, password: password }
    victim.get check_signed_in_path
    expect(JSON.parse(victim.response.body)["signed_in"]).to eq("true")

    delete delete_user_admin_users_path, params: { id: target.id, password: password }
    patch restore_user_admin_users_path, params: { id: target.id }
    expect(User.find(target.id).token_version).to eq(1)

    victim.get check_signed_in_path
    expect(JSON.parse(victim.response.body)["signed_in"]).to eq("false")
    expect(JwtAuthenticator.user_for("Bearer #{token}")).to be_nil

    fresh = open_session
    fresh.post login_authentication_path, params: { username_email: target.username, password: password }
    fresh.get check_signed_in_path
    expect(JSON.parse(fresh.response.body)["signed_in"]).to eq("true")
    expect(JwtAuthenticator.user_for("Bearer #{User.find(target.id).token}")).to eq(target)
  end
end
