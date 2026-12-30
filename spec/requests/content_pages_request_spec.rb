# frozen_string_literal: true

require "rails_helper"

# Chunk 17: announcements (staff + admin), dismiss, faqs, help centre form,
# getting started, quick access links, settings, changelog, template partials.
#
# Gate summary (verified in the controllers):
#   AnnouncementsController   < StaffAreaController   ensure_staff except dismiss
#   Admin::AnnouncementsController < AdminAreaController   ensure_admin
#   FaqsController            index public; everything else ensure_admin -> redirect "/"
#   HelpController, GettingStartedController, TemplateController: public
#   QuickAccessLinksController: check_user (admin only)
#   SettingsController: signed_in only (any role)
# Guests get current_user = User.new (never nil).
RSpec.describe "Content pages (part 2)",
  type: :request,
  mutant_expression: [
    "AnnouncementsController*",
    "Admin::AnnouncementsController*",
    "StaticPagesController*",
    "FaqsController*",
    "HelpController*",
    "GettingStartedController*",
    "QuickAccessLinksController*",
    "SettingsController*",
    "ChangelogController*",
    "TemplateController*",
  ] do
  def login_redirect?(path)
    expect(response).to have_http_status(:found)
    expect(CGI.unescape(response.location)).to include("/login?back_to=#{path}")
  end

  # ------------------------------------------------------------------
  describe "AnnouncementsController (staff area, volunteer announcements)" do
    let(:admin) { create(:user, :admin) }
    let!(:volunteer_ann) { create(:announcement, :volunteer, user: admin, description: "Vol news") }
    let!(:admin_ann) { create(:announcement, :admin, user: admin, description: "Admins only news") }

    it "sends a guest to login for every staff action" do
      [
        -> { get announcements_path }, -> { get new_announcement_path },
        -> { get announcement_path(volunteer_ann) }, -> { get edit_announcement_path(volunteer_ann) },
        -> { post announcements_path, params: { announcement: { description: "x", public_goal: "volunteer" } } },
        -> { patch announcement_path(volunteer_ann), params: { announcement: { description: "x" } } },
        -> { delete announcement_path(volunteer_ann) }
      ].each do |call|
        instance_exec(&call)
        expect(response).to have_http_status(:found)
        expect(response.location).to include("/login")
      end
      expect(Announcement.count).to eq(2)
      expect(volunteer_ann.reload.description).to eq("Vol news")
    end

    it "bounces a regular user to root with an alert" do
      sign_in_as(:regular)
      get announcements_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      expect { delete announcement_path(volunteer_ann) }.not_to change(Announcement, :count)
    end

    it "lets staff list only volunteer announcements" do
      sign_in_as(:staff)
      get announcements_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Vol news")
      expect(response.body).not_to include("Admins only news")
    end

    it "lets staff create a volunteer announcement owned by them" do
      staff = sign_in_as(:staff)
      expect {
        post announcements_path, params: { announcement: { description: "Hello", public_goal: "volunteer", active: true } }
      }.to change(Announcement, :count).by(1)
      expect(response).to redirect_to(announcements_path)
      expect(flash[:notice]).to eq("You've successfully created an announcement for Volunteers")
      expect(Announcement.last).to have_attributes(user_id: staff.id, public_goal: "volunteer", description: "Hello")
    end

    it "names the audience in French when the locale is French" do
      sign_in_as(:staff)
      post announcements_path, params: { announcement: { description: "Bonjour", public_goal: "volunteer", active: true }, locale: "fr" }
      expect(flash[:notice]).to eq(I18n.t("admin_pages.announcements.flash.created", audience: "Bénévoles", locale: :fr))
    end

    it "stops staff creating a non-volunteer announcement" do
      sign_in_as(:staff)
      expect {
        post announcements_path, params: { announcement: { description: "Hello", public_goal: "all" } }
      }.not_to change(Announcement, :count)
      expect(response).to redirect_to(new_announcement_path)
      expect(flash[:alert]).to eq("Please select another public goal")
    end

    it "refuses a staff announcement with no audience and saves nothing" do
      sign_in_as(:staff)
      expect {
        post announcements_path, params: { announcement: { description: "Hello" } }
      }.not_to change(Announcement, :count)
      expect(response).to redirect_to(new_announcement_path)
      expect(flash[:alert]).to include("The announcement was not created.")
    end

    it "lets an admin create any audience through the staff controller" do
      sign_in_as(:admin)
      expect {
        post announcements_path, params: { announcement: { description: "Hi all", public_goal: "all" } }
      }.to change(Announcement.all_users, :count).by(1)
    end

    %w[all admin staff regular_user].each do |goal|
      it "stops staff re-targeting a volunteer announcement to '#{goal}' via update" do
        sign_in_as(:staff)
        patch announcement_path(volunteer_ann), params: { announcement: { public_goal: goal } }
        expect(response).to redirect_to(new_announcement_path)
        expect(flash[:alert]).to eq("Please select another public goal")
        expect(volunteer_ann.reload.public_goal).to eq("volunteer")
      end
    end

    it "lets staff edit a volunteer announcement while keeping its audience" do
      sign_in_as(:staff)
      patch announcement_path(volunteer_ann), params: { announcement: { description: "Edited", public_goal: "volunteer" } }
      expect(response).to redirect_to(announcements_path)
      expect(volunteer_ann.reload.description).to eq("Edited")
    end

    it "lets an admin re-target an announcement to any audience" do
      sign_in_as(:admin)
      patch announcement_path(volunteer_ann), params: { announcement: { public_goal: "all" } }
      expect(response).to redirect_to(announcements_path)
      expect(volunteer_ann.reload.public_goal).to eq("all")
    end

    it "blocks staff from updating or deleting an admin announcement" do
      sign_in_as(:staff)
      patch announcement_path(admin_ann), params: { announcement: { description: "hacked" } }
      expect(response).to redirect_to(new_announcement_path)
      expect(admin_ann.reload.description).to eq("Admins only news")
      expect { delete announcement_path(admin_ann) }.not_to change(Announcement, :count)
    end

    it "keeps an admin-only announcement's show and edit pages from staff" do
      sign_in_as(:staff)
      get announcement_path(admin_ann)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You cannot access this area.")
      expect(response.body).not_to include("Admins only news")
      get edit_announcement_path(admin_ann)
      expect(response).to redirect_to(root_path)
    end

    it "lets staff read and open the edit form of a volunteer announcement" do
      sign_in_as(:staff)
      get announcement_path(volunteer_ann)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Vol news")
      get edit_announcement_path(volunteer_ann)
      expect(response).to have_http_status(:ok)
    end

    it "lets an admin read and open the edit form of an admin-only announcement" do
      sign_in_as(:admin)
      get announcement_path(admin_ann)
      expect(response).to have_http_status(:ok)
      get edit_announcement_path(admin_ann)
      expect(response).to have_http_status(:ok)
    end

    it "lets staff delete a volunteer announcement" do
      sign_in_as(:staff)
      expect { delete announcement_path(volunteer_ann) }.to change(Announcement, :count).by(-1)
      expect(response).to redirect_to(announcements_path)
      expect(flash[:notice]).to eq("Announcement Deleted")
    end

    it "lets an admin update and delete an admin announcement via the staff controller" do
      sign_in_as(:admin)
      patch announcement_path(admin_ann), params: { announcement: { description: "edited" } }
      expect(admin_ann.reload.description).to eq("edited")
      expect { delete announcement_path(admin_ann) }.to change(Announcement, :count).by(-1)
    end

    it "404s for an unknown announcement id (show)" do
      sign_in_as(:staff)
      get announcement_path(id: 0)
      expect(response).to have_http_status(:not_found)
    end

    it "renders the new form for staff" do
      sign_in_as(:staff)
      get new_announcement_path
      expect(response).to have_http_status(:ok)
    end
  end

  # ------------------------------------------------------------------
  describe "Admin::AnnouncementsController" do
    let(:admin) { create(:user, :admin) }
    let!(:ann) { create(:announcement, :staff, user: admin, description: "Staff news") }

    it "sends guests to login, regular users and staff to root" do
      %i[guest regular staff].each do |role|
        sign_in_as(role)
        get admin_announcements_path
        expect_admin_area_bounce(guest: role == :guest)
        expect { delete admin_announcement_path(ann) }.not_to change(Announcement, :count)
        patch admin_announcement_path(ann), params: { announcement: { description: "x" } }
        expect(ann.reload.description).to eq("Staff news")
        post admin_announcements_path, params: { announcement: { description: "x", public_goal: "all" } }
        expect(Announcement.count).to eq(1)
        post logout_path
      end
    end

    it "lists all announcements for an admin" do
      create(:announcement, :volunteer, user: admin, description: "Vol news")
      create(:announcement, :volunteer, user: create(:user, :staff), description: "Other author news")
      sign_in_as(:admin)
      get admin_announcements_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Staff news", "Vol news", "Other author news")
      get new_admin_announcement_path
      expect(response).to have_http_status(:ok)
      get admin_announcement_path(ann)
      expect(response).to have_http_status(:ok)
      get edit_admin_announcement_path(ann)
      expect(response).to have_http_status(:ok)
    end

    it "names who dismissed each announcement without querying per announcement" do
      sign_in_as(:admin)
      users = create_list(:user, 7, :regular_user)
      few = create(:announcement, :volunteer, user: admin, description: "Few")
      users.first(2).each { |u| AnnouncementDismiss.create!(announcement: few, user: u) }
      many = create(:announcement, :volunteer, user: admin, description: "Many")
      users.each { |u| AnnouncementDismiss.create!(announcement: many, user: u) }
      none = create(:announcement, :volunteer, user: admin, description: "None")
      gone = create(:user, :regular_user)
      AnnouncementDismiss.create!(announcement: none, user: gone)
      gone.update_column(:deleted, true)

      queries = selects_on("announcement_dismisses", "users") { get admin_announcements_path }

      page = Nokogiri::HTML(response.body)
      cells = page.css("span[data-bs-toggle=tooltip]").map { |span| [span["title"], span.text.squish] }
      expect(cells.map(&:last)).to include("Dismissed by: 2 Users", "Dismissed by: 7 Users", "Dismissed by: 1 User")
      expect(cells.map(&:first)).to include(users.first(2).map(&:username).join(", "), "")
      expect(cells.map(&:first).find { |t| t.end_with?("And more") }.split(", ").size).to eq(5)
      expect(queries.grep(/FROM "announcement_dismisses" WHERE "announcement_dismisses"."announcement_id"/).size).to eq(1)
    end

    it "creates an announcement for any audience string" do
      admin = sign_in_as(:admin)
      post admin_announcements_path, params: { announcement: { description: "Hello", public_goal: "all", active: true, end_date: "2030-01-01" } }
      expect(response).to redirect_to(admin_announcements_path)
      expect(flash[:notice]).to eq("You've successfully created an announcement for All Visitors (Even not signed in)")
      expect(Announcement.last).to have_attributes(user_id: admin.id, public_goal: "all", active: true, end_date: Date.new(2030, 1, 1))
    end

    it "refuses a typo'd or blank audience and saves nothing" do
      sign_in_as(:admin)
      expect {
        post admin_announcements_path, params: { announcement: { description: "Typo", public_goal: "evryone" } }
      }.not_to change(Announcement, :count)
      expect(response).to redirect_to(new_admin_announcement_path)
      expect(flash[:alert]).to include("The announcement was not created.", "Public goal")
      expect {
        post admin_announcements_path, params: { announcement: { description: "Blank" } }
      }.not_to change(Announcement, :count)
      expect(response).to redirect_to(new_admin_announcement_path)
      expect(flash[:alert]).to include("The announcement was not created.")
    end

    it "refuses to change an announcement to an unknown audience" do
      sign_in_as(:admin)
      news = create(:announcement, :all, description: "Keep")
      patch admin_announcement_path(news), params: { announcement: { public_goal: "evryone" } }
      expect(flash[:alert]).to include("The announcement was not updated.")
      expect(news.reload.public_goal).to eq("all")
    end

    it "requires the announcement param" do
      sign_in_as(:admin)
      post admin_announcements_path, params: {}
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to match(/announcement/)
    end

    it "updates and deletes" do
      sign_in_as(:admin)
      patch admin_announcement_path(ann), params: { announcement: { description: "edited", active: false } }
      expect(response).to redirect_to(admin_announcements_path)
      expect(flash[:notice]).to eq("Announcement updated")
      expect(ann.reload).to have_attributes(description: "edited", active: false)
      expect { delete admin_announcement_path(ann) }.to change(Announcement, :count).by(-1)
      expect(flash[:notice]).to eq("Announcement Deleted")
    end

    it "destroys the dismissal rows with the announcement" do
      reader = create(:user, :regular_user)
      AnnouncementDismiss.create!(user: reader, announcement: ann)
      sign_in_as(:admin)
      expect { delete admin_announcement_path(ann) }.to change(AnnouncementDismiss, :count).by(-1)
    end
  end

  # ------------------------------------------------------------------
  describe "announcement visibility on the homepage and dismiss persistence" do
    let(:admin) { create(:user, :admin) }

    def ann!(goal, text, **attrs)
      create(:announcement, user: admin, public_goal: goal, description: text, **attrs)
    end

    it "shows 'all' announcements to a guest (as 'To All Visitors') but nothing role-specific" do
      ann!("all", "Everyone news")
      ann!("staff", "Staff-only news")
      ann!("admin", "Admin-only news")
      ann!("volunteer", "Volunteer-only news")
      get root_path
      expect(response.body).to include("To All Visitors", "Everyone news")
      expect(response.body).not_to include("Staff-only news", "Admin-only news", "Volunteer-only news")
    end

    it "hides inactive and expired announcements, shows ones expiring today or never" do
      ann!("all", "Inactive news", active: false)
      ann!("all", "Expired news", end_date: Date.yesterday)
      ann!("all", "Ends today news", end_date: Time.zone.today)
      ann!("all", "Open-ended news", end_date: nil)
      get root_path
      expect(response.body).to include("Ends today news", "Open-ended news")
      expect(response.body).not_to include("Inactive news", "Expired news")
    end

    it "shows each audience block to the right role" do
      ann!("staff", "Staff-only news")
      ann!("admin", "Admin-only news")
      ann!("volunteer", "Volunteer-only news")

      sign_in_as(:regular)
      get root_path
      expect(response.body).not_to include("Staff-only news", "Admin-only news", "Volunteer-only news")
      post logout_path

      sign_in_as(:staff)
      get root_path
      expect(response.body).to include("Staff-only news", "Volunteer-only news")
      expect(response.body).not_to include("Admin-only news")
      post logout_path

      sign_in_as(:admin)
      get root_path
      expect(response.body).to include("Admin-only news")
      post logout_path

      vol = create(:user, :regular_user)
      vol.programs.create!(program_type: Program::VOLUNTEER)
      log_in!(vol)
      get root_path
      expect(response.body).to include("Volunteer-only news")
      expect(response.body).not_to include("Staff-only news")
    end

    it "shows regular_user announcements to signed-in users only, once, apart from the 'all' ones" do
      ann!("regular_user", "Regular-only news")
      ann!("all", "Everyone news")
      get root_path
      expect(response.body).not_to include("Regular-only news")
      expect(response.body.scan("Everyone news").size).to eq(1)

      sign_in_as(:regular)
      get root_path
      expect(response.body.scan("Regular-only news").size).to eq(1)
      expect(response.body.scan("Everyone news").size).to eq(1)
      expect(response.body).to include("To All Users", "To All Visitors")
    end

    it "renders announcement text escaped (no markup injection)" do
      ann!("all", "<script>alert(1)</script><b>bold</b>")
      get root_path
      expect(response.body).not_to include("<script>alert(1)</script>")
      expect(response.body).to include("&lt;script&gt;alert(1)&lt;/script&gt;")
    end

    describe "PUT /announcements/dismiss", mutant_expression: "AnnouncementsController#dismiss" do
      let!(:news) { ann!("all", "Everyone news") }

      it "persists a dismissal for a signed-in user and hides it for them only" do
        user = sign_in_as(:regular)
        other = create(:user, :regular_user)
        expect {
          put dismiss_announcements_path(announcement_id: news.id)
        }.to change { AnnouncementDismiss.where(user: user, announcement: news).count }.from(0).to(1)
        expect(response).to have_http_status(:no_content)
        get root_path
        expect(response.body).not_to include("Everyone news")
        post logout_path
        sign_in_as(:regular) # a different user still sees it
        get root_path
        expect(response.body).to include("Everyone news")
        expect(other).to be_present
      end

      it "refuses a guest without inserting anything" do
        put dismiss_announcements_path(announcement_id: news.id)
        expect(response).to have_http_status(:unauthorized)
        expect(AnnouncementDismiss.count).to eq(0)
      end

      it "answers an unknown announcement id with 404 and inserts nothing" do
        sign_in_as(:regular)
        expect {
          put dismiss_announcements_path(announcement_id: 0)
        }.not_to change(AnnouncementDismiss, :count)
        expect(response).to have_http_status(:not_found)
      end

      it "keeps one row when the same announcement is dismissed again" do
        user = sign_in_as(:regular)
        2.times do
          put dismiss_announcements_path(announcement_id: news.id)
          expect(response).to have_http_status(:no_content)
        end
        expect(AnnouncementDismiss.where(user: user, announcement: news).count).to eq(1)
      end

      it "dismissal survives the expiry window: an expired announcement stays hidden, a re-activated one stays dismissed" do
        user = sign_in_as(:regular)
        put dismiss_announcements_path(announcement_id: news.id)
        news.update!(active: false)
        news.update!(active: true)
        get root_path
        expect(response.body).not_to include("Everyone news")
        expect(AnnouncementDismiss.where(user: user).count).to eq(1)
      end
    end
  end

  # ------------------------------------------------------------------
  describe "FaqsController" do
    let!(:faq1) { create(:faq, title_en: "First?", body_en: "<b>Bold</b><script>x()</script>", order: 1) }
    let!(:faq2) { create(:faq, title_en: "Second?", order: 2) }
    let(:valid_params) { { faq: { title_en: "T en", title_fr: "T fr", body_en: "B en", body_fr: "B fr" } } }

    it "lists FAQs publicly in order and sanitizes the body" do
      get faqs_path
      expect(response).to have_http_status(:ok)
      expect(response.body.index("First?")).to be < response.body.index("Second?")
      expect(response.body).to include("<b>Bold</b>")
      expect(response.body).not_to include("<script>x()</script>")
      expect(response.body).not_to include("New Entry")
    end

    it "shows the French title for the fr locale" do
      faq1.update!(title_fr: "Premier ?")
      get faqs_path(locale: "fr")
      expect(response.body).to include("Premier ?")
    end

    it "shows admin controls to an admin only" do
      sign_in_as(:admin)
      get faqs_path
      expect(response.body).to include("New Entry", edit_faq_path(faq1))
    end

    it "sends a guest to the login page and other non-admins to root for every write action" do
      %i[guest regular staff].each do |role|
        sign_in_as(role)
        [
          -> { get new_faq_path }, -> { get edit_faq_path(faq1) },
          -> { post faqs_path, params: valid_params },
          -> { patch faq_path(faq1), params: { faq: { title_en: "hacked" } } },
          -> { delete faq_path(faq1) }
        ].each do |call|
          instance_exec(&call)
          expect_admin_area_bounce(guest: role == :guest)
        end
        put reorder_faqs_path, params: { data: [faq2.id, faq1.id] }, as: :json
        expect(response).to role == :guest ? have_http_status(:unauthorized) : have_http_status(:forbidden)
        expect(Faq.count).to eq(2)
        expect(faq1.reload.title_en).to eq("First?")
        expect(faq1.order).to eq(1)
        post logout_path
      end
    end

    it "answers a guest script or JSON write request with 401" do
      post faqs_path, params: valid_params, as: :json
      expect(response).to have_http_status(:unauthorized)
      get new_faq_path, xhr: true, headers: { "Accept" => "text/javascript" }
      expect(response).to have_http_status(:unauthorized)
      expect(Faq.count).to eq(2)
    end

    it "lets an admin create (renders a fresh form, 200), update, and delete" do
      sign_in_as(:admin)
      expect { post faqs_path, params: valid_params }.to change(Faq, :count).by(1)
      expect(response).to have_http_status(:ok)
      expect(flash[:notice]).to eq("Created FAQ successfully")
      get faqs_path
      expect(flash[:notice]).to be_nil

      patch faq_path(faq1), params: { faq: { title_en: "Edited" } }
      expect(response).to redirect_to(faqs_path)
      expect(faq1.reload.title_en).to eq("Edited")

      expect { delete faq_path(faq1) }.to change(Faq, :count).by(-1)
      expect(response).to redirect_to(faqs_path)
    end

    it "rejects an invalid create with 422 and says what failed" do
      sign_in_as(:admin)
      expect { post faqs_path, params: { faq: { title_en: "only title" } } }.not_to change(Faq, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to start_with(I18n.t("errors.faqs.not_created"))
      expect(flash[:alert]).not_to include("successfully")
    end

    describe "PATCH /faqs/:id" do
      before { sign_in_as(:admin) }

      it "redirects to the list with the Done notice, shown once" do
        patch faq_path(faq1), params: { faq: { title_en: "Edited" } }
        expect(response).to redirect_to(faqs_path)
        expect(flash[:notice]).to eq("Done")
        follow_redirect!
        expect(response.body).to include("Done")
        get faqs_path
        expect(response.body).not_to include("Done")
      end

      it "saves each permitted field" do
        patch faq_path(faq1),
              params: { faq: { title_en: "T en", title_fr: "T fr", body_en: "B en", body_fr: "B fr", order: 7 } }
        expect(faq1.reload).to have_attributes(
          title_en: "T en", title_fr: "T fr", body_en: "B en", body_fr: "B fr", order: 7
        )
      end

      it "ignores a parameter that is not permitted" do
        patch faq_path(faq1), params: { faq: { title_en: "Edited", id: faq2.id, created_at: 1.year.ago.iso8601 } }
        expect(faq1.reload.title_en).to eq("Edited")
        expect(faq1.created_at).to be > 1.day.ago
        expect(Faq.unscoped.pluck(:id)).to contain_exactly(faq1.id, faq2.id)
      end

      it "re-renders the edit form with the failure alert and changes nothing" do
        patch faq_path(faq1), params: { faq: { title_en: "" } }
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Edit FAQ")
        expect(flash.to_h).to eq("alert" => "The FAQ entry was not updated. Title en This field is required.")
        expect(faq1.reload.title_en).to eq("First?")
      end

      it "answers 404 for an unknown FAQ" do
        patch faq_path(id: 0), params: { faq: { title_en: "Edited" } }
        expect(response).to have_http_status(:not_found)
      end
    end

    it "rejects an invalid update with 422 and says what failed" do
      sign_in_as(:admin)
      patch faq_path(faq1), params: { faq: { title_en: "" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("The FAQ entry was not updated. Title en This field is required.")
      expect(faq1.reload.title_en).to eq("First?")
    end

    it "shows the update failure alert on the rendered form only, not on the next page" do
      sign_in_as(:admin)
      patch faq_path(faq1), params: { faq: { title_en: "" } }
      expect(response.body).to include("The FAQ entry was not updated.")
      get faqs_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("The FAQ entry was not updated.")
    end

    it "reorders by the submitted id list, appending unmentioned FAQs" do
      faq3 = create(:faq, order: 3)
      sign_in_as(:admin)
      put reorder_faqs_path, params: { data: [faq3.id, faq1.id] }, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("ping")
      expect(Faq.unscoped.order(:order).pluck(:id)).to eq([faq3.id, faq1.id, faq2.id])
    end

    it "is a no-op with empty data and ignores an unknown id while ordering the listed FAQs" do
      sign_in_as(:admin)
      put reorder_faqs_path, params: {}, as: :json
      expect(response).to have_http_status(:ok)
      expect(Faq.unscoped.order(:order).pluck(:id, :order)).to eq([[faq1.id, 1], [faq2.id, 2]])
      put reorder_faqs_path, params: { data: [faq2.id, 0] }, as: :json
      expect(response).to have_http_status(:ok)
      expect(Faq.unscoped.order(:order).pluck(:id, :order)).to eq([[faq2.id, 0], [faq1.id, 1]])
    end

    it "404s for an unknown id on edit" do
      sign_in_as(:admin)
      get edit_faq_path(id: 0)
      expect(response).to have_http_status(:not_found)
    end
  end

  # ------------------------------------------------------------------
  describe "HelpController (support form)" do
    let(:comments) { "I cannot book the laser cutter room" }
    let(:params) do
      { help: { name: "Pat Visitor", email: "pat@example.test", subject: "Booking does not work", comments: comments } }
    end

    def team_copy = deliveries.find { |m| m.to == ["uottawa.makerepo@gmail.com"] }

    it "renders the form for guests and users" do
      get help_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('name="help[subject]"', 'name="help[comments]"')
      sign_in_as(:regular)
      get help_path
      expect(response).to have_http_status(:ok)
    end

    it "submits as a guest: persisted, redirected, and the issue email goes to the support team, with the submitted address in Reply-To" do
      deliveries.clear
      expect {
        perform_enqueued_jobs { post help_path, params: params }
      }.to change(Help, :count).by(1).and not_change(User, :count)
      expect(response).to redirect_to(help_path)
      expect(flash[:notice]).to eq("Your issue has been submitted.")
      expect(Help.last.gh_issue_number.to_s).to eq("111")
      expect(Help.last.user).to be_nil
      expect(deliveries.size).to eq(1)
      mail = deliveries.last
      expect(mail.to).to eq(["uottawa.makerepo@gmail.com"])
      expect(mail.reply_to).to eq(["pat@example.test"])
      expect(mail.subject).to eq("Issue Report | Booking does not work")
      expect(mail.body.encoded).to include(comments)
    end

    # the submitted address is only the reporter's contact, never a recipient
    it "never addresses the mail to the submitted address" do
      deliveries.clear
      other = { help: params[:help].merge(email: "someone@example.test", comments: "See the attached notes") }
      perform_enqueued_jobs { post help_path, params: other }
      mail = deliveries.last
      expect(mail.to).to eq(["uottawa.makerepo@gmail.com"])
      expect(mail.cc).to be_blank
      expect(mail.bcc).to be_blank
      expect(mail.reply_to).to eq(["someone@example.test"])
      expect(mail.body.encoded).to include("See the attached notes")
    end

    it "sends a signed-in user a copy at the account address, never the typed one, and the team its own copy" do
      user = sign_in_as(:regular)
      deliveries.clear
      typed = { help: params[:help].merge(email: "typed@example.test") }
      perform_enqueued_jobs { post help_path, params: typed }
      expect(deliveries.map { |m| [m.to, m.cc, m.bcc] })
        .to contain_exactly([[user.email], nil, nil], [["uottawa.makerepo@gmail.com"], nil, nil])
      expect(deliveries.flat_map { |m| Array(m.to) + Array(m.cc) + Array(m.bcc) }).not_to include("typed@example.test")
    end

    it "writes the signed-in user's copy in their language and the team's copy in English" do
      user = sign_in_as(:regular, locale: "fr")
      deliveries.clear
      perform_enqueued_jobs { post help_path, params: params }
      expect(deliveries.size).to eq(2)
      reporter = deliveries.find { |m| m.to == [user.email] }
      team = deliveries.find { |m| m.to == ["uottawa.makerepo@gmail.com"] }

      expect(reporter.subject).to eq("Signalement de problème | Booking does not work")
      expect(CGI.unescapeHTML(reporter.body.decoded)).to include("Nous avons reçu la demande d'aide suivante", comments)
      expect(team.subject).to eq("Issue Report | Booking does not work")
      expect(CGI.unescapeHTML(team.body.decoded))
        .to include("We have received the following help request", user.email, comments, "Thank you,")
      expect(CGI.unescapeHTML(team.body.decoded)).not_to include("Bonjour", "Merci,", "Vous avez reçu")
    end

    it "sends a guest no copy" do
      deliveries.clear
      perform_enqueued_jobs { post help_path, params: params }
      expect(deliveries.flat_map { |m| Array(m.to) + Array(m.cc) + Array(m.bcc) }).not_to include("pat@example.test")
    end

    it "tells the team the typed contact details when a signed-in user shares them, and not otherwise" do
      user = sign_in_as(:regular)
      typed = { help: params[:help].merge(name: "Typed Name", email: "typed@example.test"), share_email: "1" }
      deliveries.clear
      perform_enqueued_jobs { post help_path, params: typed }
      expect(team_copy.body.encoded).to include("typed@example.test", "Typed Name")
      expect(deliveries.find { |m| m.to == [user.email] }.body.encoded).to include("typed@example.test", "Typed Name")
      deliveries.clear
      perform_enqueued_jobs { post help_path, params: typed.except(:share_email) }
      expect(deliveries.map { |m| m.body.encoded }.join).not_to include("typed@example.test")
    end

    it "words the team mail for a web-form guest as coming from the help page" do
      deliveries.clear
      perform_enqueued_jobs { post help_path, params: params }
      expect(deliveries.last.body.encoded).to include("submitted through the MakerRepo help page")
    end

    it "defangs a guest's text in the GitHub issue" do
      posted = nil
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue) do |_svc, **kw|
        posted = kw
        { number: 9 }
      end
      guest = { help: params[:help].merge(subject: "See @someone and #123 now", comments: "ping @someone a&b") }
      perform_enqueued_jobs { post help_path, params: guest }
      zwj = "\u200D"
      expect(posted[:title]).to eq("See @#{zwj}someone and ##{zwj}123 now")
      expect(posted[:body]).to eq("ping @#{zwj}someone a&amp;b")
    end

    it "defangs the GitHub issue for a signed-in user too" do
      posted = nil
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue) do |_svc, **kw|
        posted = kw
        { number: 9 }
      end
      sign_in_as(:regular)
      perform_enqueued_jobs { post help_path, params: { help: params[:help].merge(subject: "See @someone and #123 now") } }
      expect(posted[:title]).to eq("See @\u200Dsomeone and #\u200D123 now")
    end

    it "defangs the GitHub issue on the JSON endpoint" do
      posted = nil
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue) do |_svc, **kw|
        posted = kw
        { number: 9 }
      end
      sign_in_as(:regular)
      perform_enqueued_jobs do
        put "/send_email", params: { subject: "See @someone and #123 now", comments: "Help please" }.to_json,
                           headers: { "Content-Type" => "application/json" }
      end
      expect(posted[:title]).to eq("See @\u200Dsomeone and #\u200D123 now")
    end

    it "shows the team the account as well as the typed name and contact details" do
      user = sign_in_as(:regular)
      deliveries.clear
      perform_enqueued_jobs do
        post help_path, params: { help: params[:help].merge(name: "Somebody Else", email: "typed@example.test"), share_email: "1" }
      end
      body = team_copy.body.encoded
      expect(body).to include("Somebody Else", "typed@example.test", user.name, user.username, user.email)
    end

    it "keeps the typed fields when the form is shown again after the limit trips" do
      counts = Hash.new(0)
      allow(RateLimitCounter).to receive(:increment) { |key, *| counts[key] += 1 }
      5.times { post help_path, params: params }
      post help_path, params: { help: params[:help].merge(subject: "My unsent subject line", comments: "My unsent text") }
      expect(response).to have_http_status(:too_many_requests)
      expect(response.body).to include("My unsent subject line", "My unsent text", "Pat Visitor")
    end

    it "still answers 429 with the form when the help param is empty and the limit has tripped" do
      counts = Hash.new(0)
      allow(RateLimitCounter).to receive(:increment) { |key, *| counts[key] += 1 }
      5.times { post help_path, params: params }
      post help_path, params: { help: { name: "" } }
      expect(response).to have_http_status(:too_many_requests)
      expect(response.body).to include('name="help[subject]"', 'name="help[comments]"')
      post help_path, params: { help: {} }, as: :json
      expect(response).to have_http_status(:too_many_requests)
      expect(response.body).to include('name="help[subject]"', 'name="help[comments]"')
    end

    it "counts the web form and the JSON endpoint separately" do
      counts = Hash.new(0)
      allow(RateLimitCounter).to receive(:increment) { |key, *| counts[key] += 1 }
      sign_in_as(:regular)
      5.times do
        put "/send_email", params: { subject: "Booking does not work", comments: "Help please" }.to_json,
                           headers: { "Content-Type" => "application/json" }
        expect(response).to have_http_status(:ok)
      end
      post help_path, params: params
      expect(response).to redirect_to(help_path)
    end

    # test env uses :null_store (never counts), so back the limiter's store with a counter
    it "allows 5 submissions an hour per visitor, then answers 429 and creates nothing" do
      counts = Hash.new(0)
      allow(RateLimitCounter).to receive(:increment) { |key, *| counts[key] += 1 }
      5.times { post help_path, params: params; expect(response).to redirect_to(help_path) }
      deliveries.clear
      expect {
        perform_enqueued_jobs { post help_path, params: params }
      }.not_to change(Help, :count)
      expect(response).to have_http_status(:too_many_requests)
      expect(deliveries).to be_empty
    end

    # M50: with Turnstile enabled (the seam is off in test) a failed verification
    # must stop the submission. Only the Cloudflare HTTP call is stubbed.
    it "refuses the submission and sends no mail when the Turnstile verification fails" do
      allow(TurnstileHelper).to receive(:verification_enabled?).and_return(true)
      siteverify = stub_request(:post, TurnstileHelper::TURNSTILE_SITEVERIFY_ENDPOINT)
                   .to_return(status: 200, body: { success: false, "error-codes" => ["invalid-input-response"] }.to_json)
      deliveries.clear
      expect {
        perform_enqueued_jobs { post help_path, params: params.merge("cf-turnstile-response" => "bad-token") }
      }.not_to change(Help, :count)
      expect(siteverify).to have_been_requested.once
      expect(response).to have_http_status(422)
      expect(flash[:alert]).to eq("Captcha check failed, please try again.")
      expect(deliveries).to be_empty
    end

    it "rejects invalid input with 422 and sends nothing" do
      deliveries.clear
      bad = { help: { name: "P", email: "not-an-email", subject: "short", comments: "" } }
      expect {
        perform_enqueued_jobs { post help_path, params: bad }
      }.not_to change(Help, :count)
      expect(response).to have_http_status(422)
      expect(flash[:alert]).to start_with("Your issue was not submitted. ")
      expect(deliveries).to be_empty
    end

    it "400s/redirects when the help param is missing" do
      post help_path, params: {}
      expect(response).to redirect_to(root_path)
    end

    it "submits and mails the team when GitHub issue creation returns no number; the job tries the issue again" do
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue).and_return({ number: nil })
      deliveries.clear
      expect {
        perform_enqueued_jobs(only: ApplicationMailDeliveryJob) do
          post help_path, params: params
          HelpFilingJob.perform_now(Help.last.id)
        end
      }.to change(Help, :count).by(1)
      expect(response).to redirect_to(help_path)
      expect(flash[:notice]).to eq("Your issue has been submitted.")
      expect(Help.last.gh_issue_number).to be_nil
      expect(deliveries.map(&:to)).to eq([["uottawa.makerepo@gmail.com"]])
      expect(HelpFilingJob).to have_been_enqueued.with(Help.last.id).at_least(:once)
    end

    it "saves who sent the request and from where, and queues its job" do
      user = sign_in_as(:regular)
      post help_path, params: { help: params[:help].merge(email: "typed@example.test"), share_email: "1" }
      expect(Help.last).to have_attributes(user: user, name: "Pat Visitor", email: "typed@example.test", share_email: true,
                                           subject: "Booking does not work", source: "help_page", gh_issue_number: nil)
      expect(HelpFilingJob).to have_been_enqueued.with(Help.last.id)
    end

    describe "what a refused submission shows" do
      def expect_form_shown_with_typed_subject
        expect(response).to have_http_status(422)
        subject_field = Nokogiri::HTML(response.body).at_css("form[action='#{help_path}'] input[name='help[subject]']")
        expect(subject_field["value"]).to eq(params[:help][:subject])
      end

      def expect_alert_not_kept_for_next_page
        get help_path
        expect(flash[:alert]).to be_nil
      end

      it "shows the form with what was typed after a failed captcha, once" do
        allow(TurnstileHelper).to receive(:verification_enabled?).and_return(true)
        stub_request(:post, TurnstileHelper::TURNSTILE_SITEVERIFY_ENDPOINT)
          .to_return(status: 200, body: { success: false }.to_json)
        expect { post help_path, params: params }.not_to change(Help, :count)
        expect(flash[:alert]).to eq("Captcha check failed, please try again.")
        expect_form_shown_with_typed_subject
        expect_alert_not_kept_for_next_page
      end

      it "shows the form with what was typed and the reason after invalid input, once" do
        invalid = { help: params[:help].merge(email: "not-an-email") }
        expect { post help_path, params: invalid }.not_to change(Help, :count)
        expect(flash[:alert]).to start_with("Your issue was not submitted. ")
        expect_form_shown_with_typed_subject
        expect_alert_not_kept_for_next_page
      end

      it "reports a database failure and shows the form with what was typed and a reference, once" do
        allow_any_instance_of(Help).to receive(:submit).and_raise(ActiveRecord::StatementInvalid, "insert failed")
        expect(Rails.error).to receive(:report).with(
          an_instance_of(ActiveRecord::StatementInvalid),
          hash_including(handled: true, context: hash_including(source: "help#create"))
        )
        expect { post help_path, params: params }.not_to change(Help, :count)
        expect(flash[:alert]).to match(/\b[0-9a-f]{8}\b/)
        expect_form_shown_with_typed_subject
        expect_alert_not_kept_for_next_page
      end
    end

    describe "with captcha verification off",
             mutant_expression: ["TurnstileHelper*", "TurnstileHelper.verification_enabled?"] do
      it "accepts a submission without a captcha answer and does not ask Cloudflare" do
        expect(TurnstileHelper.verification_enabled?).to be(false)
        expect { post help_path, params: params }.to change(Help, :count).by(1)
        expect(response).to redirect_to(help_path)
        expect(a_request(:post, TurnstileHelper::TURNSTILE_SITEVERIFY_ENDPOINT)).not_to have_been_made
      end
    end

    describe "the share-my-email box" do
      def share_email_saved(extra)
        expect { post help_path, params: params.merge(extra) }.to change(Help, :count).by(1)
        Help.last.share_email
      end

      it "counts a ticked box as yes" do
        expect(share_email_saved(share_email: "1")).to be(true)
      end

      it "counts a box that is posted as 0 or false as no" do
        expect(share_email_saved(share_email: "0")).to be(false)
        expect(share_email_saved(share_email: "false")).to be(false)
      end

      it "counts a box that is not posted as no" do
        expect(share_email_saved({})).to be_falsey
      end
    end

    it "re-renders a refused form that posts again, and the retry succeeds" do
      post help_path, params: { help: params[:help].merge(subject: "short") }
      expect(response).to have_http_status(422)
      help_form = Nokogiri::HTML(response.body).at_css("form[action='#{help_path}']")
      expect(help_form["method"]).to eq("post")
      expect(help_form.at_css("input[name='_method']")).to be_nil
      expect { post help_path, params: params }.to change(Help, :count).by(1)
      expect(response).to redirect_to(help_path)
    end
  end

  # ------------------------------------------------------------------
  describe "GettingStartedController",
    mutant_expression: [
      "GettingStartedController#setting_up_account",
      "GettingStartedController#creating_repository",
    ] do
    it "serves both guides publicly" do
      get getting_started_sua_path
      expect(response).to have_http_status(:ok)
      get getting_started_cr_path
      expect(response).to have_http_status(:ok)
      sign_in_as(:regular)
      get getting_started_sua_path
      expect(response).to have_http_status(:ok)
    end
  end

  # ------------------------------------------------------------------
  describe "QuickAccessLinksController (admin only)" do
    let(:admin) { create(:user, :admin) }

    it "redirects a guest or regular user without an id (create)" do
      post quick_access_links_create_path, params: { name: "Home", path: "/" }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("You can't do that")
      expect(QuickAccessLink.count).to eq(0)
      sign_in_as(:regular)
      post quick_access_links_create_path, params: { name: "Home", path: "/" }
      expect(response).to redirect_to(root_path)
      expect(QuickAccessLink.count).to eq(0)
    end

    it "redirects once when a non-admin supplies an id of an existing link" do
      link = QuickAccessLink.create!(user: admin, name: "Home", path: "/")
      sign_in_as(:regular)
      delete quick_access_links_delete_path(link)
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("You can't do that")
      expect(QuickAccessLink.exists?(link.id)).to be(true)
    end

    it "redirects once when an admin supplies another admin's link" do
      link = QuickAccessLink.create!(user: create(:user, :admin), name: "Home", path: "/")
      sign_in_as(:admin)
      delete quick_access_links_delete_path(link)
      expect(response).to redirect_to(root_path)
      expect(QuickAccessLink.exists?(link.id)).to be(true)
    end

    it "answers a refused pin of the header with its reason as JSON, and leaves no message behind" do
      me = sign_in_as(:admin)
      create(:quick_access_link, user: me, path: "/")
      post quick_access_links_create_path, params: { name: "Home", path: "/" }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to start_with("Quick access link not created")
      expect(flash[:alert]).to be_nil
      expect(QuickAccessLink.where(user: me).count).to eq(1)
    end

    it "answers a refused pin of a form with a redirect that says why" do
      me = sign_in_as(:admin)
      create(:quick_access_link, user: me, path: "/")
      post quick_access_links_create_path, params: { name: "Home", path: "/" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to start_with("Quick access link not created")
    end

    it "refuses a JSON request of someone who is not an admin with the reason" do
      sign_in_as(:regular)
      post quick_access_links_create_path, params: { name: "Home", path: "/" }, as: :json
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["error"]).to eq("You can't do that")
      expect(QuickAccessLink.count).to eq(0)
    end

    it "asks a guest's JSON request to sign in" do
      post quick_access_links_create_path, params: { name: "Home", path: "/" }, as: :json
      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body["error"]).to eq("Please sign in.")
      expect(QuickAccessLink.count).to eq(0)
    end

    it "lets an admin create, update, and delete their own link" do
      me = sign_in_as(:admin)
      post quick_access_links_create_path, params: { name: "Home", path: "/" }
      expect(response).to have_http_status(:no_content)
      link = QuickAccessLink.find_by!(user: me)
      expect(link).to have_attributes(name: "Home", path: "/")

      post quick_access_links_update_path(link), params: { name: "Faq", path: "/faq" }
      expect(response).to have_http_status(:no_content)
      expect(link.reload).to have_attributes(name: "Faq", path: "/faq")

      delete quick_access_links_delete_path(link), headers: { "HTTP_REFERER" => "http://www.example.com/faq" }
      expect(response).to redirect_to("http://www.example.com/faq")
      expect(QuickAccessLink.exists?(link.id)).to be(false)
    end

    it "deletes the link when an update is submitted with a blank name or path" do
      me = sign_in_as(:admin)
      link = QuickAccessLink.create!(user: me, name: "Home", path: "/")
      post quick_access_links_update_path(link), params: { name: "", path: "/" }
      expect(response).to redirect_to(user_path(me.username))
      expect(QuickAccessLink.exists?(link.id)).to be(false)
    end

    it "refuses an update to a path that is not a page, says why, and keeps the link" do
      me = sign_in_as(:admin)
      link = QuickAccessLink.create!(user: me, name: "Home", path: "/")
      post quick_access_links_update_path(link), params: { name: "Bad", path: "/no/such/route/at/all/xyz" },
                                                 headers: { "HTTP_REFERER" => "http://www.example.com/faq" }
      expect(response).to redirect_to("http://www.example.com/faq")
      expect(flash[:alert])
        .to eq("The quick access link was not updated. This address is not valid for a quick access link")
      expect(link.reload).to have_attributes(name: "Home", path: "/")
    end

    it "rejects invalid and duplicate paths with an alert redirect" do
      me = sign_in_as(:admin)
      post quick_access_links_create_path, params: { name: "Bad", path: "/no/such/route/at/all/xyz" }
      expect(response).to have_http_status(:found)
      expect(flash[:alert]).to start_with("Quick access link not created")
      post quick_access_links_create_path, params: { name: "Home", path: "/" }
      post quick_access_links_create_path, params: { name: "Home2", path: "/" }
      expect(flash[:alert]).to include("You already have a quick access link to that location")
      expect(QuickAccessLink.where(user: me).count).to eq(1)
    end

    it "does not let an admin touch another admin's link" do
      other = create(:user, :admin)
      link = QuickAccessLink.create!(user: other, name: "Home", path: "/")
      sign_in_as(:admin)
      delete quick_access_links_delete_path(link)
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("You can't do that")
      expect(QuickAccessLink.exists?(link.id)).to be(true)
    end

    it "404s for an unknown link id as admin" do
      sign_in_as(:admin)
      delete quick_access_links_delete_path(id: 0)
      expect(response).to have_http_status(:not_found)
    end
  end

  # ------------------------------------------------------------------
  describe "SettingsController (own account settings)" do
    it "sends a guest to login for both pages" do
      get settings_profile_path
      login_redirect?("/settings/profile")
      get settings_admin_path
      login_redirect?("/settings/admin")
    end

    # /settings/admin is the signed-in user's own password page, whatever the role
    it "serves both pages to any signed-in role, not just admins" do
      %i[regular staff admin].each do |role|
        sign_in_as(role)
        get settings_profile_path
        expect(response).to have_http_status(:ok), role.to_s
        get settings_admin_path
        expect(response).to have_http_status(:ok), role.to_s
        post logout_path
      end
    end
  end

  # ------------------------------------------------------------------
  describe "ChangelogController", mutant_expression: "ChangelogController#index" do
    # CHANGELOG.md is produced by the release pipeline and is not in the repository, so each
    # example stands in a file for it; the missing-file example overrides this.
    before do
      allow(File).to receive(:stat).and_call_original
      allow(File).to receive(:stat).with(Rails.root.join("CHANGELOG.md"))
        .and_return(instance_double(File::Stat, mtime: Time.utc(2026, 11, 1), size: 64))
    end

    it "renders CHANGELOG.md as HTML for guests, without the #changelog marker" do
      path = Rails.root.join("CHANGELOG.md")
      allow(File).to receive(:read).and_call_original
      allow(File).to receive(:read).with(path).and_return(+"# v1\n\n#changelog\n\n- A change\n")
      get changelog_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("<h1>")
      expect(response.body).not_to match(/^#changelog\s*$/)
    end

    it "renders the file once per version and serves it from the cache after that" do
      original = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      begin
        allow(File).to receive(:read).and_call_original
        allow(File).to receive(:read).with(Rails.root.join("CHANGELOG.md")).and_return(+"# v1\n")
        get changelog_path
        get changelog_path
        expect(File).to have_received(:read).with(Rails.root.join("CHANGELOG.md")).once
      ensure
        Rails.cache = original
      end
    end

    it "does not allow inline styles" do
      allow(File).to receive(:read).and_call_original
      allow(File).to receive(:read).with(Rails.root.join("CHANGELOG.md")).and_return(+"# v1\n\n<p style=\"color:red\">hi</p>\n")
      get changelog_path
      expect(response.body).to include("hi")
      expect(response.body).not_to include("color:red")
    end

    it "strips scripts and event handlers from raw HTML in the markdown" do
      allow(File).to receive(:read).and_call_original
      markdown = +"# v1\n\n<script>alert(1)</script>\n\n<img src=\"x\" onerror=\"alert(2)\">\n\n<a href=\"javascript:alert(3)\">link</a>\n"
      allow(File).to receive(:read).with(Rails.root.join("CHANGELOG.md")).and_return(markdown)
      get changelog_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<script>alert(1)")
      expect(response.body).not_to include("onerror")
      expect(response.body).not_to include("javascript:alert(3)")
    end

    it "does not turn a renderer error into the fallback" do
      allow(File).to receive(:read).and_call_original
      allow(File).to receive(:read).with(Rails.root.join("CHANGELOG.md")).and_return(+"# v1\n")
      allow_any_instance_of(ChangelogController).to receive(:render_markdown).and_raise(Errno::ENOENT)
      get changelog_path
      expect(response).to have_http_status(:internal_server_error)
    end

    it "shows the fallback, and caches nothing, when the file disappears between the stat and the read" do
      original = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      begin
        allow(File).to receive(:read).and_call_original
        allow(File).to receive(:read).with(Rails.root.join("CHANGELOG.md")).and_raise(Errno::ENOENT)
        get changelog_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("No changelog available.")
        allow(File).to receive(:read).with(Rails.root.join("CHANGELOG.md")).and_return(+"# Real heading\n")
        get changelog_path
        expect(response.body).to include("Real heading")
      ensure
        Rails.cache = original
      end
    end

    it "shows a fallback when there is no changelog file" do
      allow(File).to receive(:stat).and_call_original
      allow(File).to receive(:stat).with(Rails.root.join("CHANGELOG.md")).and_raise(Errno::ENOENT)
      get changelog_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("No changelog available.")
    end

    it "renders the markdown through the sanitizer: allowed tags and http(s) links only, tables kept" do
      markdown = +"# v1\n\n<script>window.x=1</script>\n\n[bad](javascript:alert(1)) [ok](https://example.test/x)\n\n| a | b |\n|---|---|\n| 1 | 2 |\n"
      allow(File).to receive(:read).and_call_original
      allow(File).to receive(:read).with(Rails.root.join("CHANGELOG.md")).and_return(markdown)
      get changelog_path
      expect(response.body).not_to include("<script>window.x=1</script>", "javascript:")
      expect(response.body).to include('href="https://example.test/x"', "<table>", "<td>1</td>")
    end
  end

  # ------------------------------------------------------------------
  describe "TemplateController (HTML fragments used by JS)" do
    it "renders layout-less fragments publicly and escapes params" do
      get template_category_path(category: "<img src=x onerror=1>")
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq('<span class="category">&lt;img src=x onerror=1&gt;</span>')
      get template_equipment_path(equipment: "Laser")
      expect(response.body).to include('<span class="equipment">Laser</span>')
      get template_certification_path(certification: "Basic")
      expect(response.body).to include('<span class="certification">Basic</span>')
      get template_file_path(file: "plan.pdf", size: "12")
      expect(response.body).to include("plan.pdf", "12 KB")
      expect(response.body).not_to include("<html")
    end

    # the comment fragment called the removed vote_path helper (always 500); route and view removed.
    it "has no comment fragment route (404)" do
      get "/template/comment"
      expect(response).to have_http_status(:not_found)
    end
  end
end
