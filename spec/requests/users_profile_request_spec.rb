# frozen_string_literal: true

require "rails_helper"

# Characterization spec for the signed-in side of UsersController: profile
# show/update, avatar, password change, flags, programs, search, likes, and the
# soft-delete / inactive visibility rules (`default_scope { where(deleted: false) }`).
# Chunk 9 "Identity".

RSpec.describe "Users profile (HTTP contract)",
  type: :request,
  mutant_expression: ["UsersController*", "SettingsController*"] do
  let(:password) { "asa32A353#" }
  let(:user) { create(:user, :regular_user) }
  let(:other) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }
  let(:admin) { create(:user, :admin) }

  before do
    block_external_http!
  end

  def login!(u, pw: password)
    post login_authentication_path, params: { username_email: u.username, password: pw }
    u
  end

  def deliveries
    ActionMailer::Base.deliveries
  end

  def json
    JSON.parse(response.body)
  end

  describe "settings pages", mutant_expression: ["SettingsController#profile", "SettingsController#admin"] do
    it "guest is redirected to login with back_to" do
      get settings_profile_path
      expect(response).to redirect_to(login_path(back_to: "/settings/profile"))
      get settings_admin_path
      expect(response).to redirect_to(login_path(back_to: "/settings/admin"))
    end

    it "signed-in user sees profile and account settings" do
      login!(user)
      get settings_profile_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("user[name]")
      get settings_admin_path
      expect(response).to have_http_status(:ok)
    end

    it "profile form keeps stored values its options do not list (legacy faculty, long student id)" do
      user.update_columns(faculty: "Common Law", student_id: "1234567890123")
      login!(user)
      get settings_profile_path
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("select[name='user[faculty]'] option[selected]")&.[]("value")).to eq("Common Law")
      student_id = page.at_css("input[name='user[student_id]']")
      expect(student_id["value"]).to eq("1234567890123")
      expect(student_id["pattern"]).to be_nil
      expect(student_id["maxlength"]).to be_nil
    end
  end

  describe "saving the profile form with legacy stored values", mutant_expression: "UsersController#update" do
    let(:student) { create(:user, :regular_user, :student) }

    before do
      student.update_columns(faculty: "Law Society", student_id: "1234567890123")
      login!(student)
    end

    it "saves another field and keeps the stored faculty and student id the form sends back" do
      patch user_path(student.username),
            params: { user: { name: "Renamed", faculty: "Law Society", student_id: "1234567890123" } }
      expect(flash[:notice]).to eq("Profile updated successfully.")
      student.reload
      expect([student.name, student.faculty, student.student_id]).to eq(["Renamed", "Law Society", "1234567890123"])
    end

    it "still refuses a new faculty or student id outside the rules" do
      patch user_path(student.username), params: { user: { faculty: "Made Up" } }
      expect(flash[:alert]).to include("Faculty")
      patch user_path(student.username), params: { user: { student_id: "123" } }
      expect(flash[:alert]).to include("Student")
      expect(student.reload.faculty).to eq("Law Society")
      expect(student.student_id).to eq("1234567890123")
    end
  end

  describe "student id is required for students", mutant_expression: "UsersController#update" do
    let(:student) { create(:user, :regular_user, :student) }

    before { login!(student) }

    it "refuses blanking the student id and keeps the stored one" do
      patch user_path(student.username), params: { user: { student_id: "" } }
      expect(flash[:alert]).to include("Student")
      expect(student.reload.student_id).to be_present
    end

    it "lets a student row stored without an id save other fields, including when the form sends the id blank" do
      student.update_columns(student_id: nil)
      patch user_path(student.username), params: { user: { name: "Renamed" } }
      expect(flash[:notice]).to eq("Profile updated successfully.")
      patch user_path(student.username), params: { user: { name: "Again", student_id: "" } }
      expect(flash[:notice]).to eq("Profile updated successfully.")
      expect(student.reload.name).to eq("Again")
    end

    it "refuses switching to a student identity without an id" do
      member = create(:user, :regular_user, identity: "community_member")
      login!(member)
      patch user_path(member.username),
            params: { user: { identity: "undergrad", program: "X", faculty: "Engineering", year_of_study: 1 } }
      expect(flash[:alert]).to include("Student")
      expect(member.reload.identity).to eq("community_member")
    end

    it "shows the field as required in the profile form" do
      get settings_profile_path
      expect(response.body).to match(/<label class="form-label required" for="user_student_id"/)
    end
  end

  describe "GET /:username web address", mutant_expression: "UsersController#show" do
    it "links an http(s) address without its scheme, and shows no link for any other value" do
      user.url = "https://example.org/me"
      user.save!(validate: false)
      get user_path(user.username)
      link = Nokogiri::HTML(response.body).at_css("a[href='https://example.org/me']")
      expect(link.text).to eq("example.org/me")

      user.url = "https://m\u00fcnchen.de/\u00e9"
      user.save!(validate: false)
      get user_path(user.username)
      expect(Nokogiri::HTML(response.body).at_css("a[href='https://m\u00fcnchen.de/\u00e9']")).to be_present

      user.url = "javascript:alert(1)"
      user.save!(validate: false)
      get user_path(user.username)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("javascript:alert")
    end
  end

  describe "GET /:username CC balance", mutant_expression: "UsersController#show" do
    before { create(:cc_money, user: user, cc: 37) }

    def balance_shown?
      response.body.match?(/37\s*<img[^>]*class="ccs"/)
    end

    it "shows the owner and staff the balance" do
      [user, staff, admin].each do |viewer|
        login!(viewer)
        get user_path(user.username)
        expect(balance_shown?).to be(true)
      end
    end

    it "hides the balance from another signed-in user and a guest but keeps reputation" do
      get user_path(user.username)
      expect(balance_shown?).to be(false)
      expect(response.body).to include("Reputation")
      login!(other)
      get user_path(user.username)
      expect(balance_shown?).to be(false)
      expect(response.body).to include("Reputation")
    end
  end

  describe "GET /:username private sections", mutant_expression: "UsersController#show" do
    let(:tabs) { %w[keys-manager profile-lockers key-certs-manager adminTabPane] }

    def tabs_shown
      tabs.select { |id| response.body.include?(%(id="#{id}")) }
    end

    it "shows a guest and another regular user none of them" do
      get user_path(user.username)
      expect(tabs_shown).to be_empty
      login!(other)
      get user_path(user.username)
      expect(tabs_shown).to be_empty
    end

    it "shows the owner the lockers" do
      login!(user)
      get user_path(user.username)
      expect(tabs_shown).to eq(%w[profile-lockers])
    end

    it "shows staff the keys and lockers" do
      login!(staff)
      get user_path(user.username)
      expect(tabs_shown).to eq(%w[keys-manager profile-lockers])
    end

    it "shows staff the key certification upload forms on the first visit to their own profile" do
      expect(staff.key_certification).to be_nil
      login!(staff)
      get user_path(staff.username)
      expect(response.body).not_to include("You have no key certifications")
      expect(response.body).to include("pdf_file_1_form")
    end

    it "shows a Teams member the key certification upload forms on the first visit to their own profile" do
      user.programs.create!(program_type: Program::TEAMS)
      login!(user)
      get user_path(user.username)
      expect(response.body).not_to include("You have no key certifications")
      expect(response.body).to include("pdf_file_1_form")
    end

    it "shows an admin every section" do
      login!(admin)
      get user_path(user.username)
      expect(tabs_shown).to match_array(tabs)
    end
  end

  # A staff member or Teams member opening their own profile gets an empty key certification row,
  # once; nobody else's visit creates one.
  describe "GET /:username key certification row", mutant_expression: "UsersController#show" do
    it "is created once for staff on their own profile" do
      login!(staff)
      expect { get user_path(staff.username) }.to change { KeyCertification.where(user_id: staff.id).count }.from(0).to(1)
      expect { get user_path(staff.username) }.not_to(change(KeyCertification, :count))
    end

    it "is created for a Teams member on their own profile" do
      user.programs.create!(program_type: Program::TEAMS)
      login!(user)
      expect { get user_path(user.username) }.to change { KeyCertification.where(user_id: user.id).count }.from(0).to(1)
    end

    it "is not created for a regular user on their own profile, nor for staff on someone else's" do
      login!(user)
      expect { get user_path(user.username) }.not_to(change(KeyCertification, :count))
      login!(staff)
      expect { get user_path(user.username) }.not_to(change(KeyCertification, :count))
      expect(staff.reload.key_certification).to be_nil
    end
  end

  describe "GET /:username.json body", mutant_expression: "UsersController#show" do
    it "gives staff the user with its card, the program types and the certifications without share tokens" do
      user.programs.create!(program_type: Program::TEAMS)
      cert = create(:certification, user: user)
      card = create(:rfid, user: user)
      login!(staff)
      get user_path(user.username), as: :json
      expect(json["user"]).to include("id" => user.id, "username" => user.username)
      expect(json["user"]["rfid"]).to eq("card_number" => card.card_number)
      expect(json["programs"]).to eq([Program::TEAMS])
      expect(json["certifications"].map { |c| c["id"] }).to eq([cert.id])
      expect(json["certifications"].first).to include("training")
      expect(json["certifications"].first).not_to have_key("share_token")
    end

    it "is a 401 with an empty body for a regular user reading someone else" do
      login!(other)
      get user_path(user.username), as: :json
      expect(response).to have_http_status(:unauthorized)
      expect(response.body).to be_blank
    end
  end

  describe "GET /:username (show)", mutant_expression: "UsersController#show" do
    it "guest: 200 public profile page" do
      get user_path(user.username)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(user.username)
    end

    it "lists a skill earned only through a proficient project, for the owner and for staff" do
      granted = create(:certification, user: user, training_session: nil, training: nil, level: "Intermediate")
      create(:proficient_project_session, certification: granted, user: user, level: "Intermediate",
                                          proficient_project: create(:proficient_project,
                                                                     training: create(:training, name_en: "Soldering EN")))
      [user, staff].each do |viewer|
        login!(viewer)
        get user_path(user.username)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Soldering EN").and include("Intermediate")
      end
    end

    it "links the profile's web address, shown without its scheme" do
      user.update_columns(url: "https://example.com/portfolio")
      get user_path(user.username)
      expect(response).to have_http_status(:ok)
      link = Nokogiri::HTML(response.body).at_css("a[href='https://example.com/portfolio']")
      expect(link.text).to eq("example.com/portfolio")
      expect(link["rel"]).to eq("noopener noreferrer")
    end

    it "does not link a stored address that is not http(s)" do
      user.url = "javascript:alert(1)"
      user.save!(validate: false)
      get user_path(user.username)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("javascript:alert(1)")
    end

    it "username lookup is case-insensitive" do
      get user_path(user.username.upcase)
      expect(response).to have_http_status(:ok)
    end

    it "unknown username: 404" do
      get user_path("nosuchuser")
      expect(response).to have_http_status(:not_found)
    end

    it "json: guest gets 401 with an empty body" do
      get user_path(user.username), as: :json
      expect(response).to have_http_status(:unauthorized)
      expect(response.body).to be_blank
    end

    it "json: a regular user gets 401 for someone else" do
      login!(other)
      get user_path(user.username), as: :json
      expect(response).to have_http_status(:unauthorized)
    end

    it "json: own profile returns user, programs, certifications" do
      login!(user)
      get user_path(user.username), as: :json
      expect(response).to have_http_status(:ok)
      expect(json.keys).to match_array(%w[user programs certifications])
      expect(json["user"]["username"]).to eq(user.username)
    end

    it "json: staff and admin may read anyone" do
      login!(staff)
      get user_path(user.username), as: :json
      expect(response).to have_http_status(:ok)
      login!(admin)
      get user_path(user.username), as: :json
      expect(response).to have_http_status(:ok)
    end

    it "json never exposes the password hash or access token in the staff profile view" do
      # User#serializable_hash excludes password and access_token
      login!(staff)
      get user_path(user.username), as: :json
      expect(json["user"]).not_to have_key("password")
      expect(json["user"]).not_to have_key("access_token")
      expect(json["user"]["username"]).to eq(user.username)
    end

    it "deactivated users still have a visible profile" do
      u = create(:user, :regular_user, deactivated_at: Time.current)
      get user_path(u.username)
      expect(response).to have_http_status(:ok)
    end

    context "soft-deleted user (deleted: true)" do
      let!(:gone) { create(:user, :regular_user, deleted: true) }

      it "is invisible to guests and regular users (404)" do
        get user_path(gone.username)
        expect(response).to have_http_status(:not_found)
        login!(other)
        get user_path(gone.username)
        expect(response).to have_http_status(:not_found)
      end

      it "is a 404 for staff, like a missing user" do
        login!(staff)
        get user_path(gone.username)
        expect(response).to have_http_status(:not_found)
      end

      it "is visible to admin through User.unscoped" do
        login!(admin)
        get user_path(gone.username)
        expect(response).to have_http_status(:ok)
      end

      it "gives an admin the deleted user's profile page and JSON, found case-insensitively" do
        login!(admin)
        get user_path(gone.username.upcase)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(CGI.escapeHTML(gone.name))
        get user_path(gone.username), as: :json
        expect(response).to have_http_status(:ok)
        expect(json["user"]).to include("id" => gone.id, "username" => gone.username)
      end
    end

    it "private repos are hidden from non-owners and shown to the owner, staff and admin" do
      repo = create(:repository, :private, title: "Hidden Gadget Title", description: "hidden gadget words")
      repo.users << user
      titles = -> { Nokogiri::HTML(response.body).css(".card .fs-5").map { |t| t.text.strip } }
      get user_path(user.username)
      expect(titles.call).to eq([])
      expect(response.body).not_to include("Hidden Gadget Title", "hidden gadget words")
      login!(other)
      get user_path(user.username)
      expect(titles.call).to eq([])
      expect(response.body).not_to include("Hidden Gadget Title")
      [user, staff, admin].each do |viewer|
        login!(viewer)
        get user_path(user.username)
        expect(titles.call).to eq(["Hidden Gadget Title"])
      end
    end

    it "staff (non-admin) sees another user's private repos" do
      repo = create(:repository, :private, title: "Staff Visible Private")
      repo.users << user
      login!(staff)
      get user_path(user.username)
      expect(Nokogiri::HTML(response.body).css(".card .fs-5").map { |t| t.text.strip }).to eq(["Staff Visible Private"])
    end

    it "shows a member's private repository to that member on their own profile only" do
      repo = create(:repository, :private, title: "Shared Private", owner: other, users: [other, user])
      login!(user)
      get user_path(user.username)
      expect(response.body).to include(repo.title)
      get user_path(other.username)
      expect(response.body).not_to include(repo.title)
    end

    it "shows the profile's repository cards 18 to a page, newest first, and numbers the tab with all of them" do
      repos = Array.new(19) do |i|
        create(:repository, owner: user, users: [user], title: format("Paged Repo %02d", i),
                            created_at: (i + 1).minutes.ago)
      end
      card_titles = -> { Nokogiri::HTML(response.body).css(".card .fs-5").map { |t| t.text.strip } }
      tab_numbers = -> { Nokogiri::HTML(response.body).css("#user-show-links .number").map(&:text) }

      get user_path(user.username)
      expect(card_titles.call).to eq(repos.first(18).map(&:title))
      expect(response.body).not_to include("Paged Repo 18")
      expect(response.body).to include("Displaying")
      expect(tab_numbers.call).to eq(%w[19 0 0])

      get user_path(user.username, page: 2)
      expect(card_titles.call).to eq(["Paged Repo 18"])
      expect(tab_numbers.call).to eq(%w[19 0 0])
    end

    it "pages the makes tab 18 to a page on its own page key" do
      original = create(:repository, owner: other, users: [other], title: "Original")
      makes = Array.new(19) do |i|
        create(:repository, owner: user, users: [user], title: format("Paged Make %02d", i), make_id: original.id,
                            created_at: (i + 1).minutes.ago)
      end
      card_titles = -> { Nokogiri::HTML(response.body).css(".card .fs-5").map { |t| t.text.strip } }

      get user_path(user.username, show: :makes)
      expect(card_titles.call).to eq(makes.first(18).map(&:title))

      get user_path(user.username, show: :makes, page_makes: 2)
      expect(card_titles.call).to eq(["Paged Make 18"])
    end

    it "counts the makes on the makes tab and above its cards, and links to their next page" do
      own = create_list(:repository, 2, owner: user, users: [user])
      19.times { |i| create(:repository, owner: user, users: [user], title: "Make #{i}", make_id: own.first.id) }
      bar = -> { Nokogiri::HTML(response.body).at_css("section.mb-3") }

      get user_path(user.username, show: :makes)
      expect(bar.call.at_css("small").text.squish).to eq("Displaying 1 - 18 of 19 makes")
      expect(Nokogiri::HTML(response.body).css("#user-show-links .number").map(&:text)).to eq(%w[2 19 0])

      get bar.call.at_css("a.page-link[rel='next']")["href"]
      expect(bar.call.at_css("small").text.squish).to eq("Displaying 19 - 19 of 19 makes")

      get user_path(user.username, show: :makes, locale: :fr)
      expect(bar.call.at_css("small").text.squish).to eq("Affichage de 1 à 18 sur 19 créations")
    end
  end

  describe "PATCH /:username (update)", mutant_expression: "UsersController#update" do
    it "guest is redirected to login" do
      patch user_path(user.username), params: { user: { name: "X" } }
      expect(response).to have_http_status(:found)
      expect(response.location).to start_with("http://www.example.com/login")
      expect(user.reload.name).not_to eq("X")
    end

    it "updates the signed-in user and redirects with notice" do
      login!(user)
      patch user_path(user.username), params: { user: { name: "Jane Doe" } }
      expect(response).to redirect_to(settings_profile_path)
      expect(flash[:notice]).to eq("Profile updated successfully.")
      expect(user.reload.name).to eq("Jane Doe")
    end

    it "ignores the :username in the path: always updates the session user" do
      login!(user)
      patch user_path(other.username), params: { user: { name: "Hijack" } }
      expect(user.reload.name).to eq("Hijack")
      expect(other.reload.name).not_to eq("Hijack")
    end

    it "opens the validation failure alert in French for a French request" do
      login!(user)
      patch user_path(user.username, locale: "fr"), params: { user: { name: "" } }
      expect(flash[:alert]).to start_with("Impossible d'enregistrer les modifications.")
    end

    it "validation failure: redirect with alert listing errors, nothing saved" do
      login!(user)
      patch user_path(user.username), params: { user: { name: "" } }
      expect(response).to redirect_to(settings_profile_path)
      expect(flash[:alert]).to start_with("Could not save changes. ")
      expect(flash[:alert]).to include("Name")
    end

    it "does not allow mass-assigning role, confirmed or locked" do
      login!(user)
      patch user_path(user.username), params: { user: { name: "Z Z", role: "admin", confirmed: false, locked: true } }
      user.reload
      expect(user.role).to eq("regular_user")
      expect(user.confirmed).to be(true)
      expect(user.locked).to be(false)
    end

    it "ignores :username: renaming an account is admin-only" do
      login!(user)
      original = user.username
      patch user_path(original), params: { user: { username: "renamed#{user.id}", name: "Still Works" } }
      expect(response).to redirect_to(settings_profile_path)
      expect(user.reload.username).to eq(original)
      expect(user.name).to eq("Still Works")
    end

    describe "waiver checkbox" do
      it "accepts the waiver for an account that never accepted it" do
        user.update_columns(read_and_accepted_waiver_form: false)
        login!(user)
        patch user_path(user.username), params: { user: { read_and_accepted_waiver_form: "1" } }
        expect(user.reload.read_and_accepted_waiver_form).to be(true)
      end

      it "leaves it unaccepted when the box is not ticked" do
        user.update_columns(read_and_accepted_waiver_form: false)
        login!(user)
        patch user_path(user.username), params: { user: { read_and_accepted_waiver_form: "0", name: "Z Z" } }
        expect(user.reload.read_and_accepted_waiver_form).to be(false)
      end

      it "cannot be withdrawn once accepted" do
        login!(user)
        patch user_path(user.username), params: { user: { read_and_accepted_waiver_form: "0" } }
        expect(user.reload.read_and_accepted_waiver_form).to be(true)
      end
    end

    it "ignores :email on profile update (the confirm-by-email flow is the only way)" do
      # :email removed from the profile update params
      login!(user)
      original = user.email
      patch user_path(user.username), params: { user: { email: "swapped@example.com", name: "Still Works" } }
      expect(response).to redirect_to(settings_profile_path)
      expect(user.reload.email).to eq(original)
      expect(user.name).to eq("Still Works")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "ignores :password on profile update so the hash column is never clobbered" do
      # :password/:password_confirmation removed from the profile update params
      login!(user)
      patch user_path(user.username),
            params: { user: { password: "NewPassw0rd!x#9", password_confirmation: "NewPassw0rd!x#9" } }
      expect(response).to redirect_to(settings_profile_path)
      expect(user.reload.password).not_to eq("NewPassw0rd!x#9")
      post login_authentication_path, params: { username_email: user.username, password: password }
      expect(response).not_to have_http_status(:internal_server_error)
    end

    it "student identity requires program, faculty, year and student id" do
      login!(user)
      patch user_path(user.username), params: { user: { identity: "undergrad" } }
      expect(flash[:alert]).to include("Could not save changes.")
      expect(user.reload.identity).to eq("community_member")
    end

    it "rejects an out-of-range URL" do
      login!(user)
      patch user_path(user.username), params: { user: { url: "javascript:alert(1)" } }
      expect(flash[:alert]).to include("Url")
    end

    it "rejects html characters in the name" do
      login!(user)
      patch user_path(user.username), params: { user: { name: "<b>x</b>" } }
      expect(flash[:alert]).to include("must not contain special HTML characters")
    end
  end

  describe "avatar", mutant_expression: ["UsersController#update", "UsersController#remove_avatar"] do
    it "accepts a png upload" do
      login!(user)
      patch user_path(user.username), params: { user: { avatar: AvatarTestHelper.png } }
      expect(response).to redirect_to(settings_profile_path)
      expect(flash[:notice]).to eq("Profile updated successfully.")
      expect(user.reload.avatar).to be_attached
    end

    it "rejects a non-image upload with the validation message" do
      login!(user)
      patch user_path(user.username), params: { user: { avatar: AvatarTestHelper.stl } }
      expect(response).to redirect_to(settings_profile_path)
      expect(flash[:alert]).to start_with("Could not save changes.")
      expect(flash[:alert]).to include("Avatar")
      expect(user.reload.avatar).not_to be_attached
    end

    # the avatar is validated by sniffed content (not the declared type, not the filename) and size
    it "refuses non-image bytes labelled image/png" do
      login!(user)
      fake = Rack::Test::UploadedFile.new("spec/support/assets/test.stl", "image/png")
      patch user_path(user.username), params: { user: { avatar: fake } }
      expect(flash[:alert]).to start_with("Could not save changes.")
      expect(user.reload.avatar).not_to be_attached
    end

    it "refuses text bytes named .png and labelled image/png" do
      login!(user)
      fake = Rack::Test::UploadedFile.new(StringIO.new("<script>alert(1)</script>"), "image/png", original_filename: "me.png")
      patch user_path(user.username), params: { user: { avatar: fake } }
      expect(user.reload.avatar).not_to be_attached
    end

    it "refuses an avatar over the size cap but accepts one under it" do
      stub_const("User::MAX_AVATAR_SIZE", AvatarTestHelper.png.size - 1)
      login!(user)
      patch user_path(user.username), params: { user: { avatar: AvatarTestHelper.png } }
      expect(user.reload.avatar).not_to be_attached
      stub_const("User::MAX_AVATAR_SIZE", AvatarTestHelper.png.size + 1)
      patch user_path(user.username), params: { user: { avatar: AvatarTestHelper.png } }
      expect(user.reload.avatar).to be_attached
    end

    # remove_avatar is DELETE; a GET does not purge the avatar
    it "DELETE /remove_avatar purges the avatar" do
      login!(user)
      patch user_path(user.username), params: { user: { avatar: AvatarTestHelper.png } }
      delete remove_avatar_users_path
      expect(response).to redirect_to(settings_profile_path)
      expect(user.reload.avatar).not_to be_attached
    end

    it "GET /remove_avatar does not remove the avatar" do
      login!(user)
      patch user_path(user.username), params: { user: { avatar: AvatarTestHelper.png } }
      get "/remove_avatar"
      expect(user.reload.avatar).to be_attached
    end

    it "the profile settings page offers the removal as a DELETE form" do
      login!(user)
      patch user_path(user.username), params: { user: { avatar: AvatarTestHelper.png } }
      get settings_profile_path
      doc = Nokogiri::HTML5(response.body)
      form = doc.at_css(%(form[action="#{remove_avatar_users_path}"]))
      expect(form).not_to be_nil
      expect(form["id"]).to eq("remove-avatar-form")
      expect(form.at_css("input[name=_method]")["value"]).to eq("delete")
      expect(form.ancestors("form")).to be_empty # not nested in the profile form
      button = doc.at_css(%(button[form="remove-avatar-form"]))
      expect(button).not_to be_nil
      expect(button["disabled"]).not_to be_nil
      expect(button["data-confirmation-message-value"]).to eq(I18n.t("settings.profile.delete_avatar_confirm"))
    end

    it "remove_avatar with no avatar is a harmless redirect" do
      login!(user)
      delete remove_avatar_users_path
      expect(response).to redirect_to(settings_profile_path)
    end

    it "remove_avatar as guest redirects to login" do
      delete remove_avatar_users_path
      expect(response.location).to start_with("http://www.example.com/login")
    end
  end

  describe "PATCH /:username/change_password",
    mutant_expression: ["UsersController#change_password", "User#store_new_password!"] do
    let(:new_pw) { "NewPassw0rd!x#9" }

    def change!(old: password, pw: new_pw, confirm: pw)
      patch change_password_user_path(user.username),
            params: { user: { old_password: old, password: pw, password_confirmation: confirm } }
    end

    it "guest is redirected to login" do
      patch change_password_user_path(user.username), params: { user: { old_password: "x" } }
      expect(response.location).to start_with("http://www.example.com/login")
    end

    it "a failed save keeps the old password, the session version and sends no mail" do
      # the result of the hashing save was ignored (session got N+1 while the DB stayed at N, success mail sent)
      login!(user)
      allow_any_instance_of(User).to receive(:bump_token_version!).and_raise(ActiveRecord::StatementInvalid, "boom")
      expect(Rails.error).to receive(:report).with(an_instance_of(ActiveRecord::StatementInvalid), hash_including(handled: true))
      perform_enqueued_jobs { change! }
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to start_with("Your new password could not be saved because of a problem on our side. Nothing was changed.")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
      user.reload
      expect(user.authenticate_password(password)).to be(true)
      expect(user.token_version).to eq(0)
      expect(user.password).to start_with("$2") # the bcrypt hash, not the plain new password
      allow_any_instance_of(User).to receive(:bump_token_version!).and_call_original
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
    end

    it "works for a legacy user whose row fails an unrelated validation (old username, stale gender)" do
      # only the password columns are written, so unrelated legacy-invalid fields cannot block the change
      user.update_columns(username: "old_user_name_longer_than_20", gender: "stale value")
      expect(user.reload).not_to be_valid
      login!(user.reload, pw: password)
      patch change_password_user_path(user.username),
            params: { user: { old_password: password, password: new_pw, password_confirmation: new_pw } }
      expect(response).to redirect_to(settings_admin_path)
      expect(user.reload.authenticate_password(new_pw)).to be(true)
      expect(user.token_version).to eq(1)
      expect(user.username).to eq("old_user_name_longer_than_20") # nothing else was touched
    end

    it "refuses a confirmation mismatch" do
      login!(user)
      change!(confirm: "different")
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to eq("Your password and password confirmation do not match.")
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "still refuses a weak plaintext password" do
      login!(user)
      change!(pw: "abc")
      expect(response).to have_http_status(:ok)
      expect(user.reload.authenticate_password(password)).to be(true)
      expect(user.token_version).to eq(0)
    end

    it "succeeds even when the bcrypt hash happens to contain the username" do
      # the hashing save re-ran the nobspw validator on the hash and failed at random
      u = create(:user, :regular_user, username: "hunterxsmith")
      login!(u)
      forced = "$2a$12$" + ("a" * 22) + "hunterxsmith" + ("b" * 19)
      allow(BCrypt::Password).to receive(:create).and_return(BCrypt::Password.new(forced))
      patch change_password_user_path(u.username),
            params: { user: { old_password: password, password: new_pw, password_confirmation: new_pw } }
      expect(response).to redirect_to(settings_admin_path)
      expect(u.reload.password).to eq(forced)
    end

    it "changes the password, emails the owner, redirects with notice" do
      login!(user)
      perform_enqueued_jobs { change! }
      expect(response).to redirect_to(settings_admin_path)
      expect(flash[:notice]).to eq("Password changed successfully, an email will be sent to confirm.")
      expect(user.reload.authenticate_password(new_pw)).to be(true)
      expect(deliveries.size).to eq(1)
      expect(deliveries.first.to).to eq([user.email])
      expect(deliveries.first.subject).to eq("MakerRepo | Your password has been changed")
    end

    # change_password only takes the password fields.
    it "ignores email and username posted alongside the password" do
      login!(user)
      original = user.slice(:email, :username, :name)
      patch change_password_user_path(user.username),
            params: { user: { old_password: password, password: new_pw, password_confirmation: new_pw,
                              email: "hijack@example.com", username: "hijacked", name: "Hijacked" } }
      user.reload
      expect(user.authenticate_password(new_pw)).to be(true)
      expect(user.slice(:email, :username, :name)).to eq(original)
    end

    # update({}) does not re-hash the stored bcrypt hash
    it "blank or missing new password: re-renders (200), password still works, no email" do
      login!(user)
      [{}, { password: "", password_confirmation: "" }].each do |extra|
        patch change_password_user_path(user.username), params: { user: { old_password: password }.merge(extra) }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("New password cannot be blank.")
      end
      user.reload
      expect(user.authenticate_password(password)).to be(true)
      expect(user.pword).to eq(password)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "wrong old password: re-renders settings/admin (200) with alert, unchanged" do
      login!(user)
      change!(old: "wrong")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Incorrect current password.")
      expect(user.reload.authenticate_password(password)).to be(true)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "mismatched confirmation: re-renders (200), unchanged" do
      login!(user)
      change!(confirm: "other")
      expect(response).to have_http_status(:ok)
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "does not terminate other sessions or force re-login" do
      login!(user)
      change!
      get check_signed_in_path
      expect(json["signed_in"]).to eq("true")
    end

    it "a missing current password: re-renders (200) asking for it, unchanged, no email" do
      login!(user)
      perform_enqueued_jobs { change!(old: "") }
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to eq("Please enter your current password.")
      expect(user.reload.authenticate_password(password)).to be(true)
      expect(user.token_version).to eq(0)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "checks the current password first, then a blank new one, then the confirmation, then the strength" do
      login!(user)
      change!(old: "wrong", pw: "", confirm: "x")
      expect(flash[:alert]).to eq("Incorrect current password.")
      change!(pw: "", confirm: "x")
      expect(flash[:alert]).to eq("New password cannot be blank.")
      change!(pw: "abc", confirm: "abd")
      expect(flash[:alert]).to eq("Your password and password confirmation do not match.")
      change!(pw: "abc")
      expect(flash[:alert]).to be_nil
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "a weak new password re-renders (200) the form with the strength error, no flash, no email" do
      login!(user)
      checked = User.find(user.id)
      checked.plaintext_password_problems("abc")
      perform_enqueued_jobs { change!(pw: "abc") }
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to be_nil
      expect(response.body).to include(CGI.escapeHTML(checked.errors[:password].first))
      expect(user.reload.token_version).to eq(0)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "the session that changes the password keeps the new token version" do
      login!(user)
      change!
      expect(session[:token_version]).to eq(1)
      expect(session[:user_id]).to eq(user.id)
    end

    it "a change made with a Bearer token stores nothing in the cookie session, ends that token and mails the owner" do
      token = user.token
      perform_enqueued_jobs do
        patch change_password_user_path(user.username),
              params: { user: { old_password: password, password: new_pw, password_confirmation: new_pw } },
              headers: { "Authorization" => "Bearer #{token}" }
      end
      expect(response).to redirect_to(settings_admin_path)
      expect(flash[:notice]).to eq("Password changed successfully, an email will be sent to confirm.")
      expect(session[:token_version]).to be_nil
      expect(user.reload.authenticate_password(new_pw)).to be(true)
      expect(deliveries.map(&:to)).to eq([[user.email]])
      get check_signed_in_path, headers: { "Authorization" => "Bearer #{token}" }
      expect(json["signed_in"]).to eq("false")
    end
  end

  describe "flags (staff moderation)",
    mutant_expression: ["UsersController#flag", "UsersController#unflag", "UsersController#remove_flag",
                        "UsersController#remove_flags_of",
                        "Flaggable*"] do
    it "staff can flag, appending messages" do
      login!(staff)
      post flag_users_path, params: { flagged_user: user.id, flag_message: "late" }
      expect(response).to redirect_to(user_path(user.username))
      post flag_users_path, params: { flagged_user: user.id, flag_message: "again" }
      user.reload
      expect(user.flagged).to be(true)
      expect(user.flag_message).to eq("; late; again")
    end

    it "regular user cannot flag: sent home, nothing changes" do
      login!(other)
      post flag_users_path, params: { flagged_user: user.id, flag_message: "x" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      expect(user.reload.flagged).to be_falsey
    end

    it "guest is redirected to login" do
      post flag_users_path, params: { flagged_user: user.id, flag_message: "x" }
      expect(response.location).to start_with("http://www.example.com/login")
    end

    it "staff can unflag; regular users cannot" do
      user.update_columns(flagged: true, flag_message: "; bad")
      login!(other)
      post unflag_users_path, params: { flagged_user: user.id }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      expect(user.reload.flagged).to be(true)
      login!(staff)
      post unflag_users_path, params: { flagged_user: user.id }
      expect(response).to redirect_to(user_path(user.username))
      user.reload
      expect(user.flagged).to be(false)
      expect(user.flag_message).to be_nil
    end

    it "a regular user cannot remove a flag message" do
      # #remove_flag requires staff/admin like flag/unflag
      user.update_columns(flagged: true, flag_message: "; bad")
      login!(other)
      put remove_flag_users_path, params: { repo_user_id: user.id, flag_msg: "bad" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      user.reload
      expect(user.flagged).to be(true)
      expect(user.flag_message).to eq("; bad")
    end

    it "staff and admin can remove a flag message" do
      [staff, admin].each do |actor|
        user.update_columns(flagged: true, flag_message: "; bad")
        login!(actor)
        put remove_flag_users_path, params: { repo_user_id: user.id, flag_msg: "bad" }
        expect(response).to redirect_to(user_path(user.username))
        expect(user.reload.flagged).to be(false)
        expect(user.flag_message).to eq("")
      end
    end

    def flag_member(text)
      post flag_users_path, params: { flagged_user: user.id, flag_message: text }
    end

    def remove(text)
      put remove_flag_users_path, params: { repo_user_id: user.id, flag_msg: text }
      expect(response).to redirect_to(user_path(user.username))
    end

    def stored_flag
      user.reload.slice(:flagged, :flag_message).symbolize_keys
    end

    it "lists a flag once, however often it is sent" do
      login!(staff)
      ["late", "late", "again", "late"].each { |text| flag_member(text) }

      expect(stored_flag).to eq(flagged: true, flag_message: "; late; again")
    end

    it "adds a text that is only part of an entry already listed" do
      user.update_columns(flagged: true, flag_message: "; late again")
      login!(staff)
      flag_member("late")

      expect(stored_flag).to eq(flagged: true, flag_message: "; late again; late")
    end

    it "keeps a text that holds the separator as two entries, and lists it once" do
      login!(staff)
      2.times { flag_member("keys; late") }

      expect(stored_flag).to eq(flagged: true, flag_message: "; keys; late")
    end

    it "flags again a member whose listed message was left unflagged" do
      user.update_columns(flagged: false, flag_message: "; late")
      login!(staff)
      flag_member("late")

      expect(stored_flag).to eq(flagged: true, flag_message: "; late")
    end

    it "removes whole entries only" do
      user.update_columns(flagged: true, flag_message: "; late again; late; keys late")
      login!(staff)
      remove("late")

      expect(stored_flag).to eq(flagged: true, flag_message: "; late again; keys late")
    end

    it "removes every entry with the same text, so that pressing twice removes nothing more" do
      user.update_columns(flagged: true, flag_message: "; late; keys; late")
      login!(staff)
      2.times { remove("late") }

      expect(stored_flag).to eq(flagged: true, flag_message: "; keys")
    end

    it "answers a repeated removal of the last entry, and one for a member who was never flagged" do
      user.update_columns(flagged: true, flag_message: "; late")
      login!(staff)
      2.times { remove("late") }
      expect(stored_flag).to eq(flagged: false, flag_message: "")

      user.update_columns(flagged: nil, flag_message: nil)
      remove("late")
      expect(stored_flag).to eq(flagged: nil, flag_message: nil)
    end

    it "keeps text written before the first entry" do
      user.update_columns(flagged: true, flag_message: "Owes a key; late")
      login!(staff)
      remove("Owes a key")
      expect(stored_flag).to eq(flagged: true, flag_message: "Owes a key; late")

      remove("late")
      expect(stored_flag).to eq(flagged: true, flag_message: "Owes a key")
    end

    it "flags, removes and clears the flags of an account whose other fields no longer pass" do
      user.update_columns(gender: "Bogus")
      expect(user.reload).not_to be_valid
      login!(staff)

      flag_member("late")
      flag_member("keys")
      expect(stored_flag).to eq(flagged: true, flag_message: "; late; keys")

      remove("late")
      expect(stored_flag).to eq(flagged: true, flag_message: "; keys")

      post unflag_users_path, params: { flagged_user: user.id }
      expect(stored_flag).to eq(flagged: false, flag_message: nil)
    end

    it "guest cannot remove a flag" do
      user.update_columns(flagged: true, flag_message: "; bad")
      put remove_flag_users_path, params: { repo_user_id: user.id, flag_msg: "bad" }
      expect(response.location).to start_with("http://www.example.com/login")
      expect(user.reload.flagged).to be(true)
    end
  end

  describe "POST /change_programs", mutant_expression: "UsersController#change_programs" do
    it "guest is redirected to login" do
      post change_programs_users_path, params: { user_id: user.id, volunteer: "1" }
      expect(response.location).to start_with("http://www.example.com/login")
    end

    it "regular user is refused with an alert" do
      login!(other)
      post change_programs_users_path, params: { user_id: user.id, volunteer: "1" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      expect(user.programs).to be_empty
    end

    it "staff adds and removes programs" do
      login!(staff)
      post change_programs_users_path, params: { user_id: user.id, volunteer: "1", dev_program: "1" }
      expect(response).to redirect_to(user_path(user.username))
      expect(flash[:notice]).to eq("The programs for #{user.name} has been updated!")
      expect(user.programs.pluck(:program_type)).to match_array([Program::VOLUNTEER, Program::DEV_PROGRAM])
      post change_programs_users_path, params: { user_id: user.id, teams: "1" }
      expect(user.programs.reload.pluck(:program_type)).to eq([Program::TEAMS])
    end

    it "flashes an alert and changes nothing when a membership cannot be saved" do
      login!(staff)
      user.programs.create!(program_type: Program::DEV_PROGRAM)
      allow_any_instance_of(Program).to receive(:destroy).and_return(false)
      post change_programs_users_path, params: { user_id: user.id, volunteer: "1" }
      expect(response).to redirect_to(user_path(user.username))
      expect(flash[:alert]).to start_with("The programs were not updated.")
      expect(user.programs.reload.pluck(:program_type)).to eq([Program::DEV_PROGRAM])
    end

    it "unknown user id: 404" do
      login!(staff)
      post change_programs_users_path, params: { user_id: 0 }
      expect(response).to have_http_status(:not_found)
    end
  end

  # the React app sends PATCH /change_programs with JSON; the route now accepts PATCH and answers JSON.
  describe "PATCH /change_programs (JSON, React app)", mutant_expression: "UsersController#change_programs" do
    let(:body) { { user_id: user.id, dev_program: true, volunteer: false } }

    def patch_programs(as_user, payload = body)
      login!(as_user)
      patch change_programs_users_path, params: payload.to_json,
                                        headers: { "Content-Type" => "application/json", "Accept" => "application/json" }
    end

    it "lets staff set programs and returns them as JSON, leaving teams alone" do
      user.programs.create!(program_type: Program::TEAMS)
      patch_programs(staff)
      expect(response).to have_http_status(:ok)
      expect(json["programs"]).to match_array([Program::DEV_PROGRAM, Program::TEAMS])
      expect(user.programs.reload.pluck(:program_type)).to match_array([Program::DEV_PROGRAM, Program::TEAMS])
    end

    it "removes a program when it is sent as false" do
      user.programs.create!(program_type: Program::VOLUNTEER)
      patch_programs(staff)
      expect(user.programs.reload.pluck(:program_type)).to eq([Program::DEV_PROGRAM])
    end

    it "refuses a regular user with 403 and changes nothing" do
      patch_programs(other)
      expect(response).to have_http_status(:forbidden)
      expect(user.programs).to be_empty
    end

    context "when removing a program is refused" do
      let(:removal) { { user_id: user.id, volunteer: false } }

      before do
        user.programs.create!(program_type: Program::DEV_PROGRAM)
        allow_any_instance_of(Program).to receive(:destroy).and_return(false)
      end

      def expect_refusal
        expect(response).to have_http_status(:unprocessable_content)
        expect(json["error"]).to start_with("The programs were not updated.")
        expect(user.programs.reload.pluck(:program_type)).to eq([Program::DEV_PROGRAM])
      end

      it "answers 422 with the error message and keeps the membership" do
        patch_programs(staff, removal)
        expect_refusal
      end

      it "answers 422 as JSON when only the request body is JSON and the client accepts HTML" do
        login!(staff)
        patch change_programs_users_path, params: removal.to_json,
                                          headers: { "Content-Type" => "application/json", "Accept" => "text/html" }
        expect_refusal
      end
    end

    it "does not touch the caller's profile (no fall-through to users#update)" do
      patch_programs(staff)
      expect(staff.reload.name).to eq(staff.name)
    end
  end

  describe "GET /users/search", mutant_expression: "UsersController#search" do
    before do
      create(:user, :regular_user, name: "Zebulon Quasar", username: "zebulonq")
    end

    it "guest gets a JSON error with 401" do
      get search_users_path, params: { search: "zebulon" }, as: :json
      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body).to eq("error" => "Please sign in.")
    end

    it "regular user gets usernames only" do
      login!(user)
      get search_users_path, params: { search: "zebulonq" }, as: :json
      expect(json["users"]).to eq([{ "username" => "zebulonq" }])
    end

    it "staff gets name and username" do
      login!(staff)
      get search_users_path, params: { search: "zebulonq" }, as: :json
      expect(json["users"]).to eq([{ "name" => "Zebulon Quasar", "username" => "zebulonq" }])
    end

    it "soft-deleted users never appear" do
      create(:user, :regular_user, name: "Deleted Dan", username: "deleteddan", deleted: true)
      login!(staff)
      get search_users_path, params: { search: "deleteddan" }, as: :json
      expect(json["users"]).to eq([])
    end

    it "inactive users do appear" do
      create(:user, :regular_user, name: "Inactive Ian", username: "inactiveian", deactivated_at: Time.current)
      login!(staff)
      get search_users_path, params: { search: "inactiveian" }, as: :json
      expect(json["users"].map { |u| u["username"] }).to include("inactiveian")
    end
  end

  describe "GET /:username/likes", mutant_expression: "UsersController#likes" do
    it "guest is redirected to login" do
      get likes_user_path(user.username)
      expect(response.location).to start_with("http://www.example.com/login")
    end

    it "lists the signed-in user's liked repos (path username is ignored)" do
      repo = create(:repository, user_id: other.id, title: "Liked Thing", share_type: "public")
      Like.create!(user_id: user.id, repository_id: repo.id)
      login!(user)
      get likes_user_path(other.username)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Liked Thing")
    end
  end

  describe "GET /:username/likes with private repositories", mutant_expression: "UsersController#likes" do
    let!(:private_repo) do
      create(:repository, user_id: other.id, title: "Hidden Thing", share_type: "private", pword: "secret")
    end
    let!(:public_repo) { create(:repository, user_id: other.id, title: "Open Thing", share_type: "public") }
    let(:viewer) { create(:user, :regular_user) }

    before do
      [private_repo, public_repo].each { |repo| Like.create!(user_id: viewer.id, repository_id: repo.id) }
    end

    it "lists only the public ones for a viewer who cannot open the private one" do
      login!(viewer)
      get likes_user_path(viewer.username)
      expect(response.body).to include("Open Thing")
      expect(response.body).not_to include("Hidden Thing")
    end

    it "lists the private one for a member of the repository" do
      private_repo.users << viewer
      login!(viewer)
      get likes_user_path(viewer.username)
      expect(response.body).to include("Hidden Thing")
    end

    it "lists the private one for its owner" do
      Like.create!(user_id: other.id, repository_id: private_repo.id)
      login!(other)
      get likes_user_path(other.username)
      expect(response.body).to include("Hidden Thing")
    end

    it "lists the private one for staff and admin" do
      [staff, admin].each do |person|
        Like.create!(user_id: person.id, repository_id: private_repo.id)
        login!(person)
        get likes_user_path(person.username)
        expect(response.body).to include("Hidden Thing")
      end
    end

    it "lists the private one once its password was entered this session" do
      login!(viewer)
      post pass_authenticate_repository_path(other.username, private_repo.id), params: { password: "secret" }
      get likes_user_path(viewer.username)
      expect(response.body).to include("Hidden Thing")
    end

    it "pages only through repositories the viewer may see" do
      13.times { |i| Like.create!(user_id: viewer.id, repository_id: create(:repository, user_id: other.id, title: "Extra #{i}", share_type: "public").id) }
      login!(viewer)
      get likes_user_path(viewer.username)
      expect(Nokogiri::HTML(response.body).css("#repositories-container .card").size).to eq(12)
      expect(response.body).not_to include("Hidden Thing")
      get likes_user_path(viewer.username, page: 2)
      expect(Nokogiri::HTML(response.body).css("#repositories-container .card").size).to eq(2)
      expect(response.body).not_to include("Hidden Thing")
    end
  end

  describe "GET /:username/likes filtered by category", mutant_expression: "UsersController#likes" do
    let!(:tagged) { create(:repository, user_id: other.id, title: "Tagged Thing", share_type: "public") }
    let!(:untagged) { create(:repository, user_id: other.id, title: "Plain Thing", share_type: "public") }

    before do
      CategoryOption.find_or_create_by!(name: "Wearable")
      Category.create!(repository_id: tagged.id, name: "Wearable")
      [tagged, untagged].each { |repo| Like.create!(user_id: user.id, repository_id: repo.id) }
      login!(user)
    end

    def listed
      %w[Tagged\ Thing Plain\ Thing].select { |title| response.body.include?(title) }
    end

    it "lists every like without a category" do
      get likes_user_path(user.username)
      expect(listed).to eq(["Tagged Thing", "Plain Thing"])
    end

    it "lists only the likes filed under a known category slug" do
      get likes_user_path(user.username, category: "wearable")
      expect(listed).to eq(["Tagged Thing"])
    end

    it "lists nothing for an unknown category slug" do
      get likes_user_path(user.username, category: "nonsense")
      expect(response).to have_http_status(:ok)
      expect(listed).to be_empty
    end

    it "ignores unknown slugs in a list of categories and lists nothing when none is known" do
      get "/#{user.username}/likes?category[]=wearable&category[]=nonsense"
      expect(listed).to eq(["Tagged Thing"])
      get "/#{user.username}/likes?category[]=nonsense"
      expect(listed).to be_empty
    end

    it "lists nothing when the category is not text or a list of text" do
      get "/#{user.username}/likes?category[wearable]=wearable"
      expect(response).to have_http_status(:ok)
      expect(listed).to be_empty
    end
  end

  describe "the other pages under a deleted user's path",
    mutant_expression: ["UsersController#likes", "UsersController#update"] do
    let!(:gone) { create(:user, :regular_user, deleted: true) }

    it "likes lists the signed-in user's own likes, never the deleted user's, for staff and admin too" do
      theirs = create(:repository, user_id: other.id, title: "Deleted Fan Pick", share_type: "public")
      # Liked while the account was active, deleted after: a deleted account cannot like anything.
      gone.restore!
      Like.create!(user_id: gone.id, repository_id: theirs.id)
      gone.soft_delete!
      mine = create(:repository, user_id: other.id, title: "Staff Pick", share_type: "public")
      [staff, admin].each do |viewer|
        Like.create!(user_id: viewer.id, repository_id: mine.id)
        login!(viewer)
        get likes_user_path(gone.username)
        expect(response.body).to include("Staff Pick")
        expect(response.body).not_to include("Deleted Fan Pick")
      end
    end

    it "the profile update and password change under that path act on the signed-in user" do
      login!(staff)
      patch user_path(gone.username), params: { user: { name: "Not Gone" } }
      expect(staff.reload.name).to eq("Not Gone")
      expect(User.unscoped.find(gone.id).name).not_to eq("Not Gone")
    end
  end

  describe "DELETE /:username (destroy)" do
    it "has no route and no action: an account is never hard-deleted from the profile" do
      expect(UsersController.action_methods).not_to include("destroy")
      login!(user)
      delete user_path(user.username)
      expect(response).to have_http_status(:not_found)
      expect(User.exists?(user.id)).to be(true)
    end
  end

  describe "makes tab privacy", mutant_expression: "UsersController#show" do
    let!(:original) { create(:repository, user_id: other.id, title: "Original Thing", share_type: "public") }
    let!(:public_make) do
      create(:repository, owner: user, users: [user], title: "Public Make", share_type: "public", make_id: original.id)
    end
    let!(:private_make) do
      create(:repository, owner: user, users: [user], title: "Secret Make Title", description: "secret make words",
                          share_type: "private", password: "secret1", make_id: original.id)
    end

    def makes_count
      response.body[%r{show=makes#user-show-links">\s*<span class="number[^"]*">(\d+)</span>}, 1]
    end

    it "hides a private make and excludes it from the count for guests and unrelated users" do
      get user_path(user.username, show: :makes)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Public Make")
      expect(response.body).not_to include("Secret Make Title", "secret make words")
      expect(makes_count).to eq("1")

      login!(other)
      get user_path(user.username, show: :makes)
      expect(response.body).to include("Public Make")
      expect(response.body).not_to include("Secret Make Title", "secret make words")
      expect(makes_count).to eq("1")
    end

    it "shows the private make to its owner, staff and admins" do
      login!(staff)
      get user_path(user.username, show: :makes)
      expect(response.body).to include("Public Make", "Secret Make Title")
      expect(makes_count).to eq("2")

      login!(user)
      get user_path(user.username, show: :makes)
      expect(response.body).to include("Public Make", "Secret Make Title")
      expect(makes_count).to eq("2")

      login!(admin)
      get user_path(user.username, show: :makes)
      expect(response.body).to include("Public Make", "Secret Make Title")
      expect(makes_count).to eq("2")
    end
  end

  describe "the delete-account dialog", mutant_expression: ["UsersController#show"] do
    def dialog_forms
      Nokogiri::HTML5(response.body).css("#delete-modal form").size
    end

    it "is part of the profile page for admins only" do
      [user, staff].each do |viewer|
        login!(viewer)
        get user_path(viewer.username)
        expect(response).to have_http_status(:ok)
        expect(Nokogiri::HTML5(response.body).css("#delete-modal")).to be_empty
      end

      login!(admin)
      get user_path(other.username)
      expect(dialog_forms).to eq(1)
    end
  end
end
