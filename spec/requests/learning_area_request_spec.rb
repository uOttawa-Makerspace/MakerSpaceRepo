require "rails_helper"

# Chunk 12 characterization of LearningAreaController (top bug hotspot: 11 fix
# commits in 12 months). Inherits DevelopmentProgramsController, whose
# `grant_access` is only `signed_in` (NOT dev-program membership), then adds
# `only_admin_access` for new/create/edit/update/destroy. Everything else
# (index, show, subskill, reorder, scorm_*) is open to any signed-in user.
#
# Guests get `current_user = User.new` (never nil), so the guest outcome is the
# `signed_in` redirect to /login?back_to=<path> (HTML) / a JSON 401
# error (JSON).

RSpec.describe "Learning area", type: :request,
  mutant_expression: ["LearningAreaController*", "LearningModuleTrackController*"] do
  include ActiveJob::TestHelper
  include ContentSpecHelpers

  let(:training) { create(:training) }
  let!(:learning_module) { create(:learning_module, training: training, title: "Soldering basics") }

  def expect_to_login(path)
    expect(response).to have_http_status(:found)
    expect(CGI.unescape(response.location)).to eq("http://www.example.com/login?back_to=#{path}")
  end

  def valid_params(overrides = {})
    { learning_module: { title: "Laser cutting 101", description: "Intro", training_id: training.id,
                         level: "Beginner", shortcut_name: "laser_101" }.merge(overrides) }
  end

  # ---------------------------------------------------------------- read pages

  describe "GET /learning_area (index)", mutant_expression: "LearningAreaController#index" do
    it "redirects a guest to login with back_to" do
      get learning_area_index_path
      expect_to_login("/learning_area")
    end

    %i[regular staff admin].each do |role|
      it "renders for a #{role} (no dev-program membership needed)" do
        sign_in_as(role)
        get learning_area_index_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Soldering basics")
      end
    end

    it "groups modules by training name and orders them by level inside a training" do
      other = create(:training, name_en: "AAA first training")
      create(:learning_module, training: other, title: "Zed module")
      create(:learning_module, training: training, title: "Adv module", level: "Advanced")
      create(:learning_module, training: training, title: "Beg module", level: "Beginner")
      sign_in_as(:regular)
      get learning_area_index_path
      body = response.body
      expect(body.index("AAA first training")).to be < body.index(training.name_en)
      expect(body.index("Beg module")).to be < body.index("Adv module")
    end
  end

  describe "GET /learning_area (index) with a module that has no training",
    mutant_expression: ["LearningAreaController#index", "LearningAreaController#subskill"] do
    before { create(:learning_module, training: nil, title: "Orphan module") }

    { "en" => "Other modules", "fr" => "Autres modules" }.each do |locale, heading|
      it "lists it in a last group headed #{heading.inspect} (#{locale})" do
        sign_in_as(:regular)
        get learning_area_index_path(locale: locale)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Orphan module", heading)
        expect(response.body.rindex(heading)).to be > response.body.index("Soldering basics")
      end
    end

    it "renders the subskill page for such a module" do
      create(:learning_module, training: nil, title: "Orphan sub", subskill: "orphans")
      sign_in_as(:regular)
      get subskill_learning_area_index_path("orphans")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("orphans")
    end
  end

  describe "GET /learning_area/:id (show)",
    mutant_expression: ["LearningAreaController#show", "LearningAreaController#set_learning_module"] do
    it "redirects a guest to login" do
      get learning_area_path(learning_module)
      expect_to_login("/learning_area/#{learning_module.id}")
    end

    it "renders the module for a regular user without an Edit link" do
      sign_in_as(:regular)
      get learning_area_path(learning_module)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Soldering basics")
      expect(response.body).not_to include(edit_learning_area_path(learning_module))
    end

    it "shows the Edit link to an admin" do
      sign_in_as(:admin)
      get learning_area_path(learning_module)
      expect(response.body).to include(edit_learning_area_path(learning_module))
    end

    it "gives the SCORM player frame a title" do
      scorm_module = create(:learning_module, :with_scorm_object, training: training, title: "Safety course")
      ExtractScormJob.perform_now(scorm_module.id)
      sign_in_as(:regular)
      get learning_area_path(scorm_module)
      frame = Nokogiri::HTML(response.body).at_css("iframe[src*='scorm_launch']")
      expect(frame["title"]).to eq("Safety course")
    end

    it "does NOT show the Edit link to staff" do
      sign_in_as(:staff)
      get learning_area_path(learning_module)
      expect(response.body).not_to include(edit_learning_area_path(learning_module))
    end

    it "answers 404 (RecordNotFound) for an unknown id" do
      sign_in_as(:regular)
      get learning_area_path(0)
      expect(response).to have_http_status(:not_found)
      expect(response.body).to include("Page not found")
    end

    it "resolves a module by shortcut_name" do
      sign_in_as(:regular)
      get shortcut_learning_area_path(learning_module.shortcut_name)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Soldering basics")
    end

    it "answers 404 (RecordNotFound) for an unknown shortcut" do
      sign_in_as(:regular)
      get shortcut_learning_area_path("nope")
      expect(response).to have_http_status(:not_found)
    end

    ["/learning_area/s/%20", "/learning_area/s/---"].each do |path|
      it "answers 404 for #{path}, a shortcut that is blank once normalised, even with modules that have none" do
        create(:learning_module, title: "No shortcut", shortcut_name: nil)
        sign_in_as(:regular)
        get path
        expect(response).to have_http_status(:not_found)
        expect(response.body).not_to include("No shortcut")
      end
    end

    it "answers 404 for a shortcut that is blank once normalised while a module is stored with an empty shortcut" do
      older = create(:learning_module, title: "Empty shortcut")
      LearningModule.where(id: older.id).update_all("shortcut_name = ''") # as stored before blanks became nil
      expect(LearningModule.connection.select_value("SELECT shortcut_name FROM learning_modules WHERE id = #{older.id}")).to eq('')
      sign_in_as(:regular)
      ["/learning_area/s/---", "/learning_area/s/%20"].each do |path|
        get path
        expect(response).to have_http_status(:not_found)
        expect(response.body).not_to include("Empty shortcut")
      end
    end

    it "still resolves a real shortcut when modules without one exist" do
      create(:learning_module, title: "No shortcut", shortcut_name: nil)
      sign_in_as(:regular)
      get "/learning_area/s/#{learning_module.shortcut_name.upcase}"
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Soldering basics")
    end

    it "renders a module that has no training, without a training name" do
      orphan = create(:learning_module, training: nil, title: "Orphan")
      sign_in_as(:regular)
      get learning_area_path(orphan)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Orphan")
    end
  end

  describe "GET /learning_area/subskill/:subskill", mutant_expression: "LearningAreaController#subskill" do
    it "redirects a guest to login" do
      get subskill_learning_area_index_path("welding")
      expect_to_login("/learning_area/subskill/welding")
    end

    it "lists only the modules with that subskill" do
      learning_module.update!(description: "SOLDER-MARKER")
      create(:learning_module, training: training, title: "Welding one", subskill: "welding", description: "WELD-MARKER")
      sign_in_as(:regular)
      get subskill_learning_area_index_path("welding")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("WELD-MARKER")
      expect(response.body).not_to include("SOLDER-MARKER")
    end

    it "shows a module's cover photo titled with that module" do
      create(:learning_module, training: training, title: "Welding one", subskill: "welding").photos.attach(
        Rack::Test::UploadedFile.new(Rails.root.join("spec/support/assets", "avatar.png"), "image/png")
      )
      sign_in_as(:regular)
      get subskill_learning_area_index_path("welding")
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).css("img[alt='Welding one']").size).to eq(1)
    end

    it "heads the page with the subskill" do
      sign_in_as(:regular)
      get subskill_learning_area_index_path("Welding")
      expect(Nokogiri::HTML5(response.body).css("h1").map { |heading| heading.text.strip }).to include("Welding")
    end

    it "renders an empty page for an unknown subskill" do
      sign_in_as(:regular)
      get subskill_learning_area_index_path("nothing")
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("Soldering basics")
    end
  end

  # the open_modal route was removed; the path now falls to show with an unknown id.
  describe "GET /learning_area/open_modal" do
    it "answers 404 for a signed-in admin" do
      sign_in_as(:admin)
      get "/learning_area/open_modal"
      expect(response).to have_http_status(:not_found)
    end
  end

  # ---------------------------------------------------------- admin-only forms

  describe "admin-only actions: role matrix" do
    it "guest is sent to login for new/create/edit/update/destroy and nothing changes" do
      get new_learning_area_path
      expect_to_login("/learning_area/new")
      expect { post learning_area_index_path, params: valid_params }.not_to change(LearningModule, :count)
      expect(response).to have_http_status(:found)
      expect(response.location).to start_with("http://www.example.com/login")
      get edit_learning_area_path(learning_module)
      expect_to_login("/learning_area/#{learning_module.id}/edit")
      patch learning_area_path(learning_module), params: { learning_module: { title: "Hacked" } }
      expect(response.location).to start_with("http://www.example.com/login")
      expect { delete learning_area_path(learning_module) }.not_to change(LearningModule, :count)
      expect(learning_module.reload.title).to eq("Soldering basics")
    end

    %i[regular staff].each do |role|
      context "as #{role}" do
        before { sign_in_as(role) }

        it "is sent home with the no-access message on new and edit" do
          get new_learning_area_path
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to eq("You don't have access to that page.")
          get edit_learning_area_path(learning_module)
          expect(response).to redirect_to(root_path)
        end

        it "cannot create, update or destroy" do
          expect { post learning_area_index_path, params: valid_params }.not_to change(LearningModule, :count)
          expect(response).to redirect_to(root_path)
          patch learning_area_path(learning_module), params: { learning_module: { title: "Hacked" } }
          expect(response).to redirect_to(root_path)
          expect(learning_module.reload.title).to eq("Soldering basics")
          expect { delete learning_area_path(learning_module) }.not_to change(LearningModule, :count)
          expect(response).to redirect_to(root_path)
        end
      end
    end
  end

  describe "GET /learning_area/new and /edit (admin)",
    mutant_expression: ["LearningAreaController#new", "LearningAreaController#edit",
                        "LearningAreaController#form_training_data"] do
    before { sign_in_as(:admin) }

    def options(field) = Nokogiri::HTML5(response.body).css("select#learning_module_#{field} option")

    it "offers the categories by name with their ids, the levels and each subskill once" do
      create(:training, name_en: "Zulu welding")
      create(:training, name_en: "Alpha sewing")
      create_list(:learning_module, 2, training: training, subskill: "Lathe")

      get new_learning_area_path

      listed = options(:training_id).map { |option| [option.text, option["value"].to_i] }
      expect(listed).to eq(Training.order(:name_en).pluck(:name_en, :id))
      levels = options(:level).map { |option| [option.text, option["value"]] }
      expected = %w[general beginner intermediate advanced].map { |key| [I18n.t("learning_area.levels.#{key}"), key] }
      expect(levels).to eq(expected)
      expect(options(:subskill).map(&:text).count("Lathe")).to eq(1)
    end

    it "renders the new form" do
      get new_learning_area_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("learning_module[title]")
      expect(response.body).to include("learning_module[scorm_package]")
    end

    it "renders the edit form with the current title" do
      get edit_learning_area_path(learning_module)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Soldering basics")
    end

    it "shows the shortcut link prefix of the real shortcut route" do
      get new_learning_area_path
      prefix = Capybara.string(response.body).find(".input-group-text code").text
      expect(prefix).to eq("/learning_area/s/")
      expect(shortcut_learning_area_path("x")).to eq("#{prefix}x")
    end

    it "keeps the level when the edit form is submitted unchanged" do
      learning_module.update!(level: "advanced")
      get edit_learning_area_path(learning_module)
      select = Capybara.string(response.body).find("select[name='learning_module[level]']")
      # A browser submits the selected option, or the first one when none is selected.
      submitted = (select.first("option[selected]", minimum: 0) || select.first("option")).value
      patch learning_area_path(learning_module), params: { learning_module: { level: submitted } }
      expect(learning_module.reload.level).to eq("advanced")
    end
  end

  describe "POST /learning_area (create, admin)", mutant_expression: "LearningAreaController#create" do
    before { sign_in_as(:admin) }

    it "persists the module, normalizes the shortcut and redirects with a notice" do
      expect { post learning_area_index_path, params: valid_params(shortcut_name: "  Laser 101! ") }
        .to change(LearningModule, :count).by(1)
      lm = LearningModule.find_by!(title: "Laser cutting 101")
      expect(response).to redirect_to(learning_area_path(lm.id))
      expect(flash[:notice]).to eq("Learning Module has been successfully created.")
      expect(lm.shortcut_name).to eq("laser_101")
      expect(lm.training).to eq(training)
      expect(lm.level).to eq("beginner")
      expect(lm.scorm_status).to eq("pending")
    end

    it "appends new modules at the end of the order" do
      post learning_area_index_path, params: valid_params
      post learning_area_index_path, params: valid_params(title: "Second", shortcut_name: "second")
      first = LearningModule.unscoped.find_by!(title: "Laser cutting 101")
      second = LearningModule.unscoped.find_by!(title: "Second")
      expect(second.order).to eq(first.order + 1)
    end

    it "capitalizes only the first letter of the title" do
      post learning_area_index_path, params: valid_params(title: "mIxed case title")
      expect(LearningModule.find_by!(shortcut_name: "laser_101").title).to eq("MIxed case title")
    end

    it "re-renders new with 422 and an alert when the title is blank" do
      expect { post learning_area_index_path, params: valid_params(title: "") }.not_to change(LearningModule, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("The learning module was not created. A title is required.")
    end

    it "rejects a duplicate title within the same training" do
      expect { post learning_area_index_path, params: valid_params(title: "Soldering basics") }
        .not_to change(LearningModule, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "allows the same title under another training" do
      other = create(:training)
      expect { post learning_area_index_path, params: valid_params(title: "Soldering basics", training_id: other.id) }
        .to change(LearningModule, :count).by(1)
    end

    it "creates a second module without a shortcut" do
      post learning_area_index_path, params: valid_params(title: "First blank", shortcut_name: "")
      expect { post learning_area_index_path, params: valid_params(title: "Second blank", shortcut_name: "") }
        .to change(LearningModule, :count).by(1)
      expect(LearningModule.where(title: ["First blank", "Second blank"]).pluck(:shortcut_name)).to eq([nil, nil])
    end

    it "rejects a duplicate shortcut_name (case-insensitive)" do
      learning_module.update!(shortcut_name: "taken")
      expect { post learning_area_index_path, params: valid_params(shortcut_name: "TAKEN") }
        .not_to change(LearningModule, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "rejects an unknown level with a 422 (the enum validates)" do
      expect { post learning_area_index_path, params: valid_params(level: "Wizard") }
        .not_to change(LearningModule, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "raises ParameterMissing -> redirect to root when learning_module is absent" do
      post learning_area_index_path, params: {}
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to include("learning_module")
    end

    it "shows the failure alert on the re-rendered form only, not on the next request" do
      post learning_area_index_path, params: valid_params(title: "")
      expect(response.body).to include("The learning module was not created.")
      get learning_area_index_path
      expect(response.body).not_to include("The learning module was not created.")
    end

    it "ignores unpermitted attributes such as order and scorm_status" do
      post learning_area_index_path, params: valid_params.deep_merge(learning_module: { order: 99, scorm_status: "ready" })
      lm = LearningModule.find_by!(shortcut_name: "laser_101")
      expect(lm.order).not_to eq(99)
      expect(lm.scorm_status).to eq("pending")
    end

    it "ignores a cc field, which learning modules do not have" do
      post learning_area_index_path, params: valid_params.deep_merge(learning_module: { cc: 5 })
      expect(response).to have_http_status(:redirect)
      expect(LearningModule.find_by!(shortcut_name: "laser_101").title).to eq("Laser cutting 101")
    end

    it "attaches photos, project files and videos" do
      photo = fixture_file_upload(Rails.root.join("spec/support/assets/avatar.png"), "image/png")
      file = fixture_file_upload(Rails.root.join("spec/support/assets/RepoFile1.pdf"), "application/pdf")
      post learning_area_index_path,
           params: valid_params.deep_merge(learning_module: { photos: [photo], project_files: [file] })
      lm = LearningModule.find_by!(shortcut_name: "laser_101")
      expect(lm.photos.map { |p| p.filename.to_s }).to eq(["avatar.png"])
      expect(lm.project_files.map { |p| p.filename.to_s }).to eq(["RepoFile1.pdf"])
    end
  end

  describe "PATCH /learning_area/:id (update, admin)", mutant_expression: "LearningAreaController#update" do
    before { sign_in_as(:admin) }

    it "updates and redirects to the show page with a notice" do
      patch learning_area_path(learning_module),
            params: { learning_module: { title: "New title", level: "Advanced", subskill: "welding" } }
      expect(response).to redirect_to(learning_area_path(learning_module.id))
      expect(flash[:notice]).to eq("Learning module successfully updated.")
      learning_module.reload
      expect(learning_module.title).to eq("New title")
      expect(learning_module.level).to eq("advanced")
      expect(learning_module.subskill).to eq("welding")
    end

    it "re-renders edit with 422 and an alert on invalid data" do
      patch learning_area_path(learning_module), params: { learning_module: { title: "" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("The learning module was not updated. A title is required.")
      expect(learning_module.reload.title).to eq("Soldering basics")
    end

    it "shows the failure alert on the rendered edit page only, not on the next page" do
      patch learning_area_path(learning_module), params: { learning_module: { title: "" } }
      expect(response.body).to include("The learning module was not updated.")

      get learning_area_index_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("The learning module was not updated.")
    end

    it "lists the categories in name order, with their ids, on the edit form shown for a failed update",
       mutant_expression: ["LearningAreaController#update", "LearningAreaController#form_training_data"] do
      create(:training, name_en: "Zulu welding")
      create(:training, name_en: "Alpha sewing")

      patch learning_area_path(learning_module), params: { learning_module: { title: "" } }

      options = Nokogiri::HTML5(response.body).css("select#learning_module_training_id option")
      listed = options.map { |option| [option.text, option["value"].to_i] }
      expect(listed).to eq(Training.order(:name_en).pluck(:name_en, :id))
      expect(options.size).to be >= 3
    end

    it "shows the stored photo and video on the edit form shown for a failed update" do
      learning_module.photos.attach(content_png_upload)
      learning_module.videos.attach(io: StringIO.new("video bytes"), filename: "demo.mp4", content_type: "video/mp4")

      patch learning_area_path(learning_module), params: { learning_module: { title: "" } }

      page = Nokogiri::HTML5(response.body)
      kept = page.css("input[type='hidden'][name='learning_module[photos][]']").map { |input| input["value"] }
      expect(kept.reject(&:blank?).size).to eq(1)
      expect(page.css(".video-item").map(&:text).join).to include("demo.mp4")
    end

    describe "stored project files and videos" do
      let(:pdf) { fixture_file_upload(Rails.root.join("spec/support/assets/RepoFile1.pdf"), "application/pdf") }

      def stored_names(attachments)
        attachments.reload.map { |attachment| attachment.filename.to_s }
      end

      before do
        %w[one.txt two.txt].each do |name|
          learning_module.project_files.attach(io: StringIO.new("bytes of #{name}"), filename: name,
                                               content_type: "text/plain")
        end
        learning_module.videos.attach(io: StringIO.new("video bytes"), filename: "demo.mp4", content_type: "video/mp4")
      end

      it "keeps the stored project files when a new project file is uploaded" do
        patch learning_area_path(learning_module), params: { learning_module: { project_files: ["", pdf] } }

        expect(response).to redirect_to(learning_area_path(learning_module.id))
        expect(stored_names(learning_module.project_files)).to contain_exactly("one.txt", "two.txt", "RepoFile1.pdf")
      end

      it "keeps the stored project files when the form is saved with no new file" do
        patch learning_area_path(learning_module),
              params: { learning_module: { title: "New title", project_files: [""] } }

        expect(learning_module.reload.title).to eq("New title")
        expect(stored_names(learning_module.project_files)).to contain_exactly("one.txt", "two.txt")
      end

      it "keeps a stored video that the form submits again, and adds a new video" do
        signed_id = learning_module.videos.first.signed_id
        new_video = fixture_file_upload(Rails.root.join("spec/support/assets/RepoFile1.pdf"), "video/mp4")

        patch learning_area_path(learning_module), params: { learning_module: { videos: [signed_id, "", new_video] } }

        expect(learning_module.videos.reload.count).to eq(2)
        expect(stored_names(learning_module.videos)).to include("demo.mp4")
      end

      it "keeps the stored video when the form is saved with no new video" do
        signed_id = learning_module.videos.first.signed_id

        patch learning_area_path(learning_module),
              params: { learning_module: { title: "New title", videos: [signed_id, ""] } }

        expect(stored_names(learning_module.videos)).to eq(["demo.mp4"])
      end

      it "removes a video when the form no longer submits it" do
        patch learning_area_path(learning_module), params: { learning_module: { videos: [""] } }

        expect(learning_module.videos.reload.count).to eq(0)
      end
    end

    it "refuses a photo that is not a JPEG, PNG, WebP or GIF image, and keeps the module as it was" do
      learning_module.photos.attach(content_png_upload)
      pdf = fixture_file_upload(Rails.root.join("spec/support/assets/RepoFile1.pdf"), "image/png")

      patch learning_area_path(learning_module), params: { learning_module: { title: "New title", photos: [pdf] } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("The learning module was not updated. " \
                                  "Photos RepoFile1.pdf has a file type that is not allowed (application/pdf)")
      learning_module.reload
      expect(learning_module.title).to eq("Soldering basics")
      expect(learning_module.photos.map { |photo| photo.filename.to_s }).to eq(["avatar.png"])
    end

    it "refuses a photo over 10 MB" do
      big = content_png_upload_of_size(Photo::MAX_IMAGE_SIZE + 1)

      patch learning_area_path(learning_module), params: { learning_module: { photos: [big] } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("The learning module was not updated. Photos big.png is too large (maximum is 10 MB)")
      expect(learning_module.reload.photos).to be_empty
    end

    it "answers 404 for an unknown module" do
      patch learning_area_path(0), params: { learning_module: { title: "x" } }
      expect(response).to have_http_status(:not_found)
    end

    it "does not reorder a module through the update params" do
      patch learning_area_path(learning_module), params: { learning_module: { title: "Again", order: 42 } }
      expect(learning_module.reload.order).not_to eq(42)
    end
  end

  describe "DELETE /learning_area/:id (destroy, admin)", mutant_expression: "LearningAreaController#destroy" do
    before { sign_in_as(:admin) }

    it "deletes the module and its tracks (html)" do
      create(:learning_module_track, learning_module: learning_module)
      expect { delete learning_area_path(learning_module) }
        .to change(LearningModule, :count).by(-1).and change(LearningModuleTrack, :count).by(-1)
      expect(response).to redirect_to(learning_area_index_path)
      expect(flash[:notice]).to eq("Learning Module has been successfully deleted.")
    end

    it "answers 204 for JSON" do
      expect { delete learning_area_path(learning_module, format: :json) }.to change(LearningModule, :count).by(-1)
      expect(response).to have_http_status(:no_content)
    end
  end

  # ------------------------------------------------------------------- reorder

  describe "PUT /learning_area/reorder", mutant_expression: "LearningAreaController#reorder" do
    let!(:second) { create(:learning_module, training: training, title: "Second module") }
    let!(:third) { create(:learning_module, training: training, title: "Third module") }

    def orders
      LearningModule.unscoped.where(id: [learning_module, second, third].map(&:id)).order(:id).pluck(:id, :order).to_h
    end

    it "redirects a guest to login and does not reorder" do
      before = orders
      put reorder_learning_area_index_path, params: { data: [third.id, second.id, learning_module.id] }
      expect(response.location).to start_with("http://www.example.com/login")
      expect(orders).to eq(before)
    end

    it "reorders for an admin: the listed ids take the existing order values in the given sequence (html)" do
      sign_in_as(:admin)
      sorted = orders.values.sort
      put reorder_learning_area_index_path, params: { data: [third.id, second.id, learning_module.id] }
      expect(response).to redirect_to(learning_area_index_path)
      expect(flash[:notice]).to eq("Successfully reordered the learning modules!")
      expect(orders).to eq({ third.id => sorted[0], second.id => sorted[1], learning_module.id => sorted[2] }.sort.to_h)
    end

    it "answers JSON { status: ok } for json" do
      sign_in_as(:admin)
      put reorder_learning_area_index_path(format: :json), params: { data: [third.id, second.id, learning_module.id] }
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq("status" => "ok")
    end

    # reorder is admin only
    %i[regular staff].each do |role|
      it "does not let a #{role} reorder the modules (admin only)" do
        before_orders = orders
        sign_in_as(role)
        put reorder_learning_area_index_path, params: { data: [third.id, second.id, learning_module.id] }
        expect(response).to redirect_to(root_path)
        expect(orders).to eq(before_orders)
      end
    end

    it "takes each listed id once, at its first place" do
      sign_in_as(:admin)
      sorted = orders.slice(third.id, second.id).values.sort
      put reorder_learning_area_index_path, params: { data: [third.id, second.id, third.id] }
      expect(orders.values_at(third.id, second.id)).to eq(sorted)
    end

    it "reorders from ids sent as numbers in a JSON body" do
      sign_in_as(:admin)
      sorted = orders.values.sort
      put reorder_learning_area_index_path, params: { data: [third.id, second.id, learning_module.id] }, as: :json
      expect(response).to have_http_status(:ok)
      expect(orders.values_at(third.id, second.id, learning_module.id)).to eq(sorted)
    end

    # The trigger is dropped with the example's transaction.
    def refuse_writes_to(learning_module)
      LearningModule.connection.execute(<<~SQL)
        CREATE FUNCTION refuse_write() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN RAISE EXCEPTION ''refused''; END';
        CREATE TRIGGER refuse_write BEFORE UPDATE ON learning_modules
        FOR EACH ROW WHEN (OLD.id = #{learning_module.id.to_i}) EXECUTE FUNCTION refuse_write();
      SQL
    end

    it "reorders nothing when the database refuses one of the rows, and answers a server error" do
      sign_in_as(:admin)
      before = orders
      refuse_writes_to(learning_module) # the last row written, after another has moved

      put reorder_learning_area_index_path, params: { data: [third.id, second.id, learning_module.id] }

      expect(response).to have_http_status(:internal_server_error)
      expect(orders).to eq(before)
    end

    it "answers 400 without data and changes nothing" do
      sign_in_as(:admin)
      before = orders
      put reorder_learning_area_index_path
      expect(response).to have_http_status(:bad_request)
      expect(orders).to eq(before)
    end

    it "answers 404 on an unknown id and reorders nothing" do
      sign_in_as(:admin)
      before = orders
      put reorder_learning_area_index_path, params: { data: [third.id, 0, learning_module.id] }
      expect(response).to have_http_status(:not_found)
      expect(orders).to eq(before)
    end
  end

  # --------------------------------------------------------------------- SCORM

  describe "SCORM upload through create/update",
    mutant_expression: ["LearningAreaController#create", "LearningAreaController#update",
                        "LearningModule#note_scorm_package_change", "LearningModule#process_scorm_package"] do
    before { sign_in_as(:admin) }

    it "queues ExtractScormJob after a create with a zip and marks the package pending" do
      zip = ScormZipHelper.create_scorm_zip
      expect do
        post learning_area_index_path, params: valid_params.deep_merge(learning_module: { scorm_package: zip })
      end.to have_enqueued_job(ExtractScormJob)
      lm = LearningModule.find_by!(shortcut_name: "laser_101")
      expect(lm.scorm_package).to be_attached
      expect(lm.scorm_status).to eq("pending")
      expect(lm.scorm_enabled).to be(true)
    end

    it "extracts the zip into scorm_package_files and flips the status to ready when the job runs" do
      zip = ScormZipHelper.create_scorm_zip("start.html")
      perform_enqueued_jobs do
        post learning_area_index_path, params: valid_params.deep_merge(learning_module: { scorm_package: zip })
      end
      lm = LearningModule.find_by!(shortcut_name: "laser_101")
      expect(lm.scorm_status).to eq("ready")
      expect(lm.scorm_entry_point).to eq("start.html")
      expect(lm.scorm_package_files.map { |f| f.filename.to_s }).to match_array(%w[imsmanifest.xml start.html])
    end

    it "queues ExtractScormJob when an update uploads a new zip" do
      zip = ScormZipHelper.create_scorm_zip
      expect do
        patch learning_area_path(learning_module), params: { learning_module: { scorm_package: zip } }
      end.to have_enqueued_job(ExtractScormJob).with(learning_module.id)
      expect(learning_module.reload.scorm_status).to eq("pending")
    end

    it "queues the job once per upload, not again on the next plain update" do
      zip = ScormZipHelper.create_scorm_zip
      patch learning_area_path(learning_module), params: { learning_module: { scorm_package: zip } }
      expect do
        patch learning_area_path(learning_module), params: { learning_module: { title: "Renamed again" } }
      end.not_to have_enqueued_job(ExtractScormJob)
    end

    it "queues no extraction when an update removes the package" do
      perform_enqueued_jobs do
        patch learning_area_path(learning_module), params: { learning_module: { scorm_package: ScormZipHelper.create_scorm_zip } }
      end
      expect(learning_module.reload.scorm_package_files).to be_attached
      patch learning_area_path(learning_module), params: { learning_module: { scorm_package: "" } }
      expect(enqueued_jobs.map { |job| job["job_class"] }).not_to include("ExtractScormJob")
      expect(learning_module.reload.scorm_package).not_to be_attached
      perform_enqueued_jobs
      expect(learning_module.reload.scorm_package_files).not_to be_attached
    end

    it "does not queue the job when a non-zip update leaves the package untouched" do
      expect do
        patch learning_area_path(learning_module), params: { learning_module: { title: "Renamed" } }
      end.not_to have_enqueued_job(ExtractScormJob)
    end

    it "purges the extracted files later when the package is removed" do
      lm = create(:learning_module, :with_scorm_object, training: training, title: "Scorm one")
      perform_enqueued_jobs { lm.touch }
      lm.reload
      lm.scorm_package.purge
      expect { lm.update!(title: "Scorm one renamed") }.not_to have_enqueued_job(ExtractScormJob)
    end
  end

  describe "SCORM package uploaded directly to storage",
    mutant_expression: ["LearningAreaController#create", "LearningAreaController#update",
                        "LearningModule#note_scorm_package_change", "LearningModule#process_scorm_package"] do
    before { sign_in_as(:admin) }

    let(:scorm_module) do
      create(:learning_module, :with_scorm_object, training: training, title: "Scorm module").tap do |lm|
        ScormExtractor.extract(lm)
        lm.reload.update_columns(scorm_status_changed_at: 1.day.ago)
      end
    end

    def upload(entry_point = "index.html") = ScormZipHelper.create_uploaded_scorm_zip(entry_point)

    def patch_module(record, attributes) = patch(learning_area_path(record), params: { learning_module: attributes })

    # The package id the re-rendered form sends back.
    def posted_back_package_id
      Capybara.string(response.body)
              .find("input[type=hidden][name='learning_module[scorm_package]'][value]", visible: :all)[:value]
    end

    def expect_queued_extraction(record)
      expect(ExtractScormJob).to have_been_enqueued.with(record.id).once
      expect(record.reload).to have_attributes(scorm_status: "pending", scorm_error: nil,
                                               scorm_status_changed_at: be_within(1.minute).of(Time.current))
    end

    def expect_extracted(record, entry_point)
      perform_enqueued_jobs
      expect(record.reload).to have_attributes(scorm_status: "ready", scorm_entry_point: entry_point)
    end

    it "queues the extraction of a new module's package" do
      post learning_area_index_path, params: valid_params(scorm_package: upload("start.html"))

      lm = LearningModule.find_by!(shortcut_name: "laser_101")
      expect_queued_extraction(lm)
      expect_extracted(lm, "start.html")
    end

    it "queues the extraction of a package that replaces another and unpacks the new one" do
      scorm_module.update_columns(scorm_error: "old reason")

      patch_module(scorm_module, scorm_package: upload("second.html"))

      expect_queued_extraction(scorm_module)
      expect_extracted(scorm_module, "second.html")
    end

    it "queues the extraction of the first package of an existing module" do
      patch_module(learning_module, scorm_package: upload)

      expect_queued_extraction(learning_module)
    end

    it "leaves the extraction alone when the edit form posts the current package back" do
      get edit_learning_area_path(scorm_module)
      current = posted_back_package_id
      before = scorm_module.reload.attributes.slice("scorm_status", "scorm_status_changed_at", "scorm_prefix")

      patch_module(scorm_module, title: "Renamed", scorm_package: current)

      expect(response).to redirect_to(learning_area_path(scorm_module.id))
      expect(ExtractScormJob).not_to have_been_enqueued
      expect(scorm_module.reload.attributes.slice(*before.keys)).to eq(before)
      expect(scorm_module.scorm_package).to be_attached
    end

    it "queues nothing more when a module is saved again after its new package" do
      package = upload
      patch_module(scorm_module, scorm_package: package)
      perform_enqueued_jobs

      expect { patch_module(scorm_module, title: "Saved again", scorm_package: package) }
        .not_to have_enqueued_job(ExtractScormJob)
      expect(scorm_module.reload.scorm_status).to eq("ready")
    end

    it "marks the new package pending though the row moved on after the module was loaded" do
      stale = LearningModule.find(learning_module.id)
      LearningModule.where(id: stale.id).update_all(scorm_status: LearningModule.scorm_statuses[:failed],
                                                    scorm_error: "written meanwhile")

      stale.update!(scorm_package: upload)

      expect(stale.reload).to have_attributes(scorm_status: "pending", scorm_error: nil)
    end

    it "unpacks the package of a create that was refused and sent again with the re-rendered form's id" do
      post learning_area_index_path, params: valid_params(title: "", scorm_package: upload("kept.html"))
      expect(response).to have_http_status(:unprocessable_content)
      expect(ExtractScormJob).not_to have_been_enqueued

      post learning_area_index_path, params: valid_params(scorm_package: posted_back_package_id)

      lm = LearningModule.find_by!(shortcut_name: "laser_101")
      expect_queued_extraction(lm)
      expect_extracted(lm, "kept.html")
    end

    it "unpacks the package of an update that was refused and sent again with the re-rendered form's id" do
      patch_module(scorm_module, title: "", scorm_package: upload("kept.html"))
      expect(response).to have_http_status(:unprocessable_content)
      expect(ExtractScormJob).not_to have_been_enqueued

      patch_module(scorm_module, title: "Scorm module", scorm_package: posted_back_package_id)

      expect_queued_extraction(scorm_module)
      expect_extracted(scorm_module, "kept.html")
    end
  end

  describe "GET /learning_area/:id/scorm_launch", mutant_expression: "LearningAreaController#scorm_launch" do
    it "redirects a guest to login" do
      get scorm_launch_learning_area_path(learning_module)
      expect(response.location).to start_with("http://www.example.com/login")
    end

    it "answers 422 JSON when the module has no ready package" do
      sign_in_as(:regular)
      get scorm_launch_learning_area_path(learning_module)
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)).to eq("error" => "SCORM package not ready")
    end

    context "with an extracted package" do
      let!(:scorm) do
        create(:learning_module, :with_scorm_object, training: training, title: "Scorm module").tap do |lm|
          ScormExtractor.extract(lm)
        end
      end

      it "redirects any signed-in user to the entry point under /scorm_assets" do
        sign_in_as(:regular)
        get scorm_launch_learning_area_path(scorm)
        expect(response).to have_http_status(:found)
        version = scorm.reload.scorm_prefix.last(36)
        expect(response.location).to eq("http://www.example.com/learning_area/#{scorm.id}/scorm_assets/#{version}/index.html")
      end
    end
  end

  describe "addresses of a package's files",
    mutant_expression: ["LearningAreaController#scorm_launch", "LearningAreaController#serve_scorm_asset",
                        "LearningModule#scorm_version", "LearningModule#scorm_launch_path",
                        "LearningModule#scorm_asset_key"] do
    before { sign_in_as(:regular) }

    let(:package_folder) { "6f9619ff-8b86-4d01-b42d-00cf4fc964ff" }
    let(:site) { create(:learning_module, training: training, title: "Versioned") }

    def unpack(entry_point, files)
      io = StringIO.new
      manifest = %(<manifest><resources><resource identifier="r" href="#{entry_point}"/></resources></manifest>)
      Zip::OutputStream.write_buffer(io) do |zip|
        files.merge("imsmanifest.xml" => manifest).each { |name, body| zip.put_next_entry(name); zip.write(body) }
      end
      io.rewind
      site.scorm_package.attach(io: io, filename: "site.zip", content_type: "application/zip")
      site.update!(scorm_status: :pending)
      ScormExtractor.extract(site)
      site.reload
    end

    def launch_address
      get scorm_launch_learning_area_path(site)
      expect(response).to have_http_status(:found)
      URI(response.location).path
    end

    def sent_headers
      response.headers.to_h.slice("content-type", "content-disposition", "content-length", "accept-ranges", "etag",
                                  "cache-control")
    end

    def assets(path) = "/learning_area/#{site.id}/scorm_assets/#{path}"

    it "gives the launch address the version of the unpacked files" do
      unpack("index.html", "index.html" => "one")

      expect(launch_address).to eq(assets("#{site.scorm_prefix.last(36)}/index.html"))
    end

    it "sends a file under the versioned address as it does under the address without a version" do
      unpack("index.html", "index.html" => "one")
      get assets("index.html")
      expect(response.body).to eq("one")
      unversioned = sent_headers

      get launch_address

      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("one")
      expect(sent_headers).to eq(unversioned)
      expect(sent_headers["cache-control"]).to include("private", "max-age=#{1.year.to_i}")
    end

    it "launches a new address after the package is replaced and finds no file under the old one" do
      unpack("index.html", "index.html" => "one")
      old_address = launch_address

      unpack("index.html", "index.html" => "two")

      expect(launch_address).not_to eq(old_address)
      get launch_address
      expect(response.body).to eq("two")
      get old_address
      expect(response).to have_http_status(:not_found)
      expect(response.headers["Cache-Control"]).to eq("no-store")
    end

    it "sends a file of a package folder that is named like a version, with and without the version" do
      unpack("#{package_folder}/page.html", "#{package_folder}/page.html" => "inside")

      get assets("#{package_folder}/page.html")
      expect(response.body).to eq("inside")

      get launch_address
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("inside")
    end

    it "keeps refusing a path that leaves the package below the version" do
      unpack("index.html", "index.html" => "one")

      get assets("#{site.scorm_prefix.last(36)}/..%2F..%2Fetc%2Fpasswd")

      expect(response).to have_http_status(:not_found)
    end

    it "launches the address without a version when the files' folder has none" do
      unpack("index.html", "index.html" => "one")
      site.update_columns(scorm_prefix: "scorm/learning_modules/#{site.id}")

      expect(launch_address).to eq(assets("index.html"))
    end

    it "finds no file at the launch address of a manifest that names no page" do
      io = StringIO.new
      Zip::OutputStream.write_buffer(io) do |zip|
        zip.put_next_entry("imsmanifest.xml")
        zip.write("<manifest><resources/></manifest>")
      end
      io.rewind
      site.scorm_package.attach(io: io, filename: "site.zip", content_type: "application/zip")
      ScormExtractor.extract(site)
      site.reload

      get launch_address

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /learning_area/:id/scorm_assets/*path with a decomposed name",
    mutant_expression: "LearningAreaController#serve_scorm_asset" do
    it "finds a file stored under the composed form of the name" do
      lm = create(:learning_module, :with_scorm_object, training: training, title: "Accents")
      prefix = "scorm/learning_modules/test_#{lm.id}_x"
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("<p>hi</p>"), filename: "caf\u00E9.html",
                                                    content_type: "text/html", key: "#{prefix}/caf\u00E9.html")
      lm.scorm_package_files.attach(blob)
      lm.update_columns(scorm_prefix: prefix, scorm_status: LearningModule.scorm_statuses[:ready])
      sign_in_as(:regular)
      get scorm_asset_learning_area_path(lm, path: "cafe\u0301.html")
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("<p>hi</p>")
    end
  end

  describe "GET /learning_area/:id/scorm_assets/*path",
    mutant_expression: %w[serve_scorm_asset stream_scorm_blob open_scorm_body set_learning_module]
      .map { |name| "LearningAreaController##{name}" } do
    # The examples below name the other private methods they check, so each of those runs only these.
    covering = lambda do |*names|
      (%w[serve_scorm_asset stream_scorm_blob open_scorm_body set_learning_module] + names)
        .map { |name| "LearningAreaController##{name}" }
    end

    let!(:scorm) do
      create(:learning_module, :with_scorm_object, training: training, title: "Scorm module").tap do |lm|
        ScormExtractor.extract(lm)
      end
    end

    it "redirects a guest to login" do
      get scorm_asset_learning_area_path(scorm, path: "index.html")
      expect(response.location).to start_with("http://www.example.com/login")
    end

    context "with extracted html, script, style and binary files" do
      let!(:site) do
        files = {
          "imsmanifest.xml" => '<manifest><resources><resource href="index.html"/></resources></manifest>',
          "index.html" => "<html><body>hi</body></html>", "app.js" => "var a = 1;", "style.css" => "a { color: red }",
          "data.bin" => "0123456789", "empty.txt" => ""
        }
        io = StringIO.new
        Zip::OutputStream.write_buffer(io) { |z| files.each { |n, body| z.put_next_entry(n); z.write(body) } }
        io.rewind
        lm = create(:learning_module, training: training, title: "Served site")
        lm.scorm_package.attach(io: io, filename: "site.zip", content_type: "application/zip")
        lm.save!
        ScormExtractor.extract(lm.reload)
        lm.reload
      end

      before { sign_in_as(:regular) }

      {
        "index.html" => ["text/html", "<html><body>hi</body></html>"],
        "app.js" => ["text/javascript", "var a = 1;"],
        "style.css" => ["text/css", "a { color: red }"]
      }.each do |path, (type, body)|
        it "serves #{path} inline as #{type} with the file's bytes and a private one-year cache",
           mutant_expression: covering.call("set_scorm_headers", "set_scorm_validators",
                                            "scorm_etag", "scorm_whole_file_range", "scorm_byte_range") do
          get scorm_asset_learning_area_path(site, path: path)
          expect(response).to have_http_status(:ok)
          expect(response.media_type).to eq(type)
          expect(response.body).to eq(body)
          expect(response.headers["Content-Disposition"]).to start_with("inline")
          expect(response.headers["Accept-Ranges"]).to eq("bytes")
          expect(response.headers["Cache-Control"]).to include("private").and include("max-age=#{1.year.to_i}")
          expect(response.headers["Cache-Control"]).not_to include("public")
          expect(response.headers["Content-Length"]).to eq(body.bytesize.to_s)
        end
      end

      def range_get(path, range)
        get scorm_asset_learning_area_path(site, path: path), headers: { "Range" => range }
      end

      context "byte ranges",
        mutant_expression: covering.call("scorm_byte_range", "scorm_suffix_range", "scorm_explicit_range",
                                         "scorm_whole_file_range", "set_scorm_headers", "scorm_refusal") do
        it "serves a byte range with 206 and the matching slice" do
          range_get("data.bin", "bytes=2-5")
          expect(response).to have_http_status(:partial_content)
          expect(response.body).to eq("2345")
          expect(response.headers["Content-Range"]).to eq("bytes 2-5/10")
          expect(response.headers["Content-Length"]).to eq("4")
        end

        it "serves an open-ended range to the end of a small file" do
          range_get("data.bin", "bytes=7-")
          expect(response).to have_http_status(:partial_content)
          expect(response.body).to eq("789")
          expect(response.headers["Content-Range"]).to eq("bytes 7-9/10")
        end

        it "serves a suffix range" do
          range_get("data.bin", "bytes=-3")
          expect(response).to have_http_status(:partial_content)
          expect(response.body).to eq("789")
        end

        it "clamps a range on a 300 MB file to a 5 MB window, read in slices of at most 1 MB" do
          allow_any_instance_of(ActiveStorage::Blob).to receive(:byte_size).and_return(314_572_800)
          sizes = []
          allow_any_instance_of(ActiveStorage::Blob).to receive(:download_chunk) do |_, r|
            sizes << r.size
            "x" * r.size
          end
          range_get("data.bin", "bytes=0-")
          expect(response).to have_http_status(:partial_content)
          expect(response.headers["Content-Range"]).to eq("bytes 0-5242879/314572800")
          expect(response.body.bytesize).to eq(5_242_880)
          expect(response.headers["Content-Length"]).to eq("5242880")
          expect(sizes.max).to be <= 1_048_576
          expect(sizes.size).to eq(5)
        end

        it "answers 200 with the whole file for a range on an empty file" do
          range_get("empty.txt", "bytes=0-")
          expect(response).to have_http_status(:ok)
          expect(response.body).to eq("")
        end

        ["bytes=5-2", "items=0-1", "bytes=0-1,4-5", "bytes=abc", "bytes=-"].each do |range|
          it "ignores the range #{range.inspect} and answers 200 with the whole file" do
            range_get("data.bin", range)
            expect(response).to have_http_status(:ok)
            expect(response.body).to eq("0123456789")
            expect(response.headers).not_to have_key("Content-Range")
          end
        end

        it "keeps the window from the requested start on a large file" do
          allow_any_instance_of(ActiveStorage::Blob).to receive(:byte_size).and_return(20_000_000)
          allow_any_instance_of(ActiveStorage::Blob).to receive(:download_chunk) { |_, r| "x" * r.size }
          range_get("data.bin", "bytes=6000000-")
          expect(response.headers["Content-Range"]).to eq("bytes 6000000-11242879/20000000")
        end

        it "takes the unit in any case, ignores surrounding spaces and reads leading zeros as decimal" do
          {
            "Bytes=2-5" => "2345", "  bytes=2-5  " => "2345", "bytes=08-09" => "89", "bytes=-08" => "23456789"
          }.each do |range, body|
            range_get("data.bin", range)
            expect([range, response.status, response.body]).to eq([range, 206, body])
          end
        end

        it "sends an empty file whole, with no length, however the range is written" do
          ["bytes=0-5", "bytes=-5"].each do |range|
            range_get("empty.txt", range)
            expect(response).to have_http_status(:ok)
            expect(response.headers["Content-Length"]).to eq("0")
            expect(response.headers).not_to have_key("Content-Range")
          end
        end
      end

      it "names the file in the inline disposition",
         mutant_expression: covering.call("set_scorm_headers") do
        get scorm_asset_learning_area_path(site, path: "data.bin")
        expect(response.headers["Content-Disposition"]).to eq(%(inline; filename="data.bin"; filename*=UTF-8''data.bin))
      end

      it "types a file whose extension says nothing by what was stored with it" do
        blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("plain words"), filename: "notes.zzz",
                                                      content_type: "text/x-notes", identify: false,
                                                      key: "#{site.scorm_prefix}/notes.zzz")
        site.scorm_package_files.attach(blob)
        get scorm_asset_learning_area_path(site, path: "notes.zzz")
        expect(response.media_type).to eq("text/x-notes")
      end

      it "answers 404 once the package is no longer ready, though its files are still stored" do
        site.update_columns(scorm_status: LearningModule.scorm_statuses[:failed], scorm_prefix: site.scorm_prefix)
        get scorm_asset_learning_area_path(site, path: "index.html")
        expect(response).to have_http_status(:not_found)
      end

      context "ranges at the edges of the file",
        mutant_expression: covering.call("scorm_byte_range", "scorm_suffix_range", "scorm_explicit_range",
                                         "scorm_whole_file_range", "set_scorm_headers", "scorm_refusal") do
        it "answers 416 for a zero-length suffix range" do
          range_get("data.bin", "bytes=-0")
          expect(response).to have_http_status(:range_not_satisfiable)
          expect(response.headers["Content-Range"]).to eq("bytes */10")
        end

        it "serves a suffix range longer than the file as the whole file with 206" do
          range_get("data.bin", "bytes=-50")
          expect(response).to have_http_status(:partial_content)
          expect(response.body).to eq("0123456789")
          expect(response.headers["Content-Range"]).to eq("bytes 0-9/10")
        end

        it "clamps an end past the file size to the last byte" do
          range_get("data.bin", "bytes=7-99")
          expect(response).to have_http_status(:partial_content)
          expect(response.body).to eq("789")
          expect(response.headers["Content-Range"]).to eq("bytes 7-9/10")
        end

        it "answers 416 for a range starting exactly at the size" do
          range_get("data.bin", "bytes=10-12")
          expect(response).to have_http_status(:range_not_satisfiable)
          expect(response.headers["Content-Range"]).to eq("bytes */10")
        end

        it "ignores an open-ended range starting exactly at the size and sends the whole file" do
          range_get("data.bin", "bytes=10-")
          expect(response).to have_http_status(:ok)
          expect(response.body).to eq("0123456789")
        end

        it "answers 416 with the size, and no-store, for a range starting past the end" do
          range_get("data.bin", "bytes=50-60")
          expect(response).to have_http_status(:range_not_satisfiable)
          expect(response.headers["Content-Range"]).to eq("bytes */10")
          expect(response.headers["Cache-Control"]).to eq("no-store")
        end
      end

      it "answers HEAD with the same headers as GET and reads nothing from storage",
         mutant_expression: covering.call("set_scorm_headers", "set_scorm_validators", "scorm_etag",
                                            "scorm_whole_file_range") do
        expect_any_instance_of(ActiveStorage::Blob).not_to receive(:download)
        expect_any_instance_of(ActiveStorage::Blob).not_to receive(:download_chunk)
        head scorm_asset_learning_area_path(site, path: "data.bin"), headers: { "Range" => "bytes=2-5" }
        expect(response).to have_http_status(:partial_content)
        expect(response.body).to eq("")
        expect(response.headers["Content-Range"]).to eq("bytes 2-5/10")
        expect(response.headers["Content-Length"]).to eq("4")
        expect(response.headers["Accept-Ranges"]).to eq("bytes")
        expect(response.headers["Cache-Control"]).to include("private")
        head scorm_asset_learning_area_path(site, path: "index.html")
        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq("text/html")
        expect(response.headers["Content-Length"]).to eq("28")
      end

      it "answers 404 with no-store and none of the success headers when the stored file is gone",
         mutant_expression: covering.call("scorm_refusal", "set_scorm_headers") do
        blob = site.scorm_package_files.blobs.find_by(key: "#{site.scorm_prefix}/data.bin")
        blob.service.delete(blob.key)
        get scorm_asset_learning_area_path(site, path: "data.bin"), headers: { "Range" => "bytes=2-5" }
        expect(response).to have_http_status(:not_found)
        expect(response.headers["Cache-Control"]).to eq("no-store")
        %w[Content-Disposition Content-Range Accept-Ranges ETag].each do |name|
          expect(response.headers).not_to have_key(name)
        end
        expect(response.headers["Content-Length"].to_i).to eq(response.body.bytesize)
        expect(response.media_type).not_to eq("application/octet-stream")
      end

      [IOError.new("storage down"), ActiveStorage::IntegrityError.new("storage down"), ScormAssetBody::ShortRead.new("short")].each do |error|
        it "answers 500 with no-store, and reports it, when the first slice cannot be read (#{error.class})" do
          allow_any_instance_of(ActiveStorage::Blob).to receive(:download_chunk).and_raise(error)
          allow(Rails.error).to receive(:report)
          get scorm_asset_learning_area_path(site, path: "index.html")
          expect(response).to have_http_status(:internal_server_error)
          expect(response.headers["Cache-Control"]).to eq("no-store")
          expect(response.headers).not_to have_key("Content-Disposition")
          blob = site.scorm_package_files.blobs.find_by(key: "#{site.scorm_prefix}/index.html")
          expect(Rails.error).to have_received(:report).with(error, handled: true, context: { blob_id: blob.id }).once
        end
      end

      it "does not hide a bug in reading the first slice: the error is raised, not answered as a storage failure" do
        allow_any_instance_of(ActiveStorage::Blob).to receive(:download_chunk).and_raise(NoMethodError, "undefined method 'x'")
        allow(Rails.error).to receive(:report)
        get scorm_asset_learning_area_path(site, path: "index.html")
        expect(response).to have_http_status(:internal_server_error)
        expect(response.headers["Cache-Control"]).not_to eq("no-store")
        expect(Rails.error).not_to have_received(:report).with(anything, hash_including(handled: true, context: { blob_id: anything }))
      end

      it "answers 304 without reading storage when the client already has the file",
         mutant_expression: covering.call("set_scorm_validators", "scorm_etag") do
        checksum = site.scorm_package_files.blobs.find_by(key: "#{site.scorm_prefix}/index.html").checksum
        expect_any_instance_of(ActiveStorage::Blob).not_to receive(:download_chunk)
        get scorm_asset_learning_area_path(site, path: "index.html"), headers: { "If-None-Match" => %("#{checksum}") }
        expect(response).to have_http_status(:not_modified)
        expect(response.body).to eq("")
        expect(response.headers["ETag"]).to eq(%("#{checksum}"))
        expect(response.headers["Cache-Control"]).to include("private")
      end

      it "sends the file when the validator does not match",
         mutant_expression: covering.call("set_scorm_validators", "scorm_etag") do
        get scorm_asset_learning_area_path(site, path: "index.html"), headers: { "If-None-Match" => %("other") }
        expect(response).to have_http_status(:ok)
        expect(response.headers["ETag"]).to be_present
      end

      it "sends no-store with a 404 for an unknown path",
         mutant_expression: covering.call("scorm_refusal") do
        get scorm_asset_learning_area_path(site, path: "nope.html")
        expect(response).to have_http_status(:not_found)
        expect(response.headers["Cache-Control"]).to eq("no-store")
      end
    end

    it "answers 404 for a path that was not extracted" do
      sign_in_as(:regular)
      get scorm_asset_learning_area_path(scorm, path: "missing.html")
      expect(response).to have_http_status(:not_found)
    end

    it "answers 404 for path traversal attempts (the key is looked up verbatim)" do
      sign_in_as(:regular)
      get "/learning_area/#{scorm.id}/scorm_assets/..%2F..%2Fetc%2Fpasswd"
      expect(response).to have_http_status(:not_found)
    end

    it "answers 404 when the package is not ready" do
      sign_in_as(:regular)
      get scorm_asset_learning_area_path(learning_module, path: "index.html")
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /learning_area/:id/scorm_commit",
    mutant_expression: ["LearningAreaController#scorm_commit", "LearningAreaController#scorm_state_params"] do
    let(:user) { create(:user, :regular_user) }
    let(:learning_module) do
      create(:learning_module, :with_scorm_object, training: training, title: "Ready package").tap do |lm|
        lm.update_columns(scorm_status: LearningModule.scorm_statuses[:ready], scorm_prefix: "scorm/learning_modules/test_#{lm.id}_x")
      end
    end
    let(:state) { { "cmi.completion_status" => "incomplete", "cmi.location" => "slide-3", "cmi.suspend_data" => "abc" } }

    def commit(id, body = state)
      post scorm_commit_learning_area_path(id), params: body, as: :json
    end

    it "answers a guest with a JSON 401 error and stores nothing" do
      expect { commit(learning_module.id) }.not_to change(LearningModuleTrack, :count)
      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body).to eq("error" => "Please sign in.")
    end

    it "creates the user's track and stores only whitelisted cmi keys" do
      log_in!(user)
      expect { commit(learning_module.id, state.merge("cmi.evil" => "x", "admin" => "true")) }
        .to change { user.learning_module_tracks.count }.by(1)
      expect(response).to have_http_status(:ok)
      expect(response.body).to be_blank
      track = user.learning_module_tracks.last
      expect(track.status).to eq("in_progress")
      expect(track.scorm_state).to eq(state)
    end

    # The terminate commit is a beacon (src/scorm_commit_service.js): an
    # application/json body that cannot carry headers, so no X-CSRF-Token. The route
    # asks for JSON, which is the legacy JSON exemption; what protects it is the
    # media type (CORS preflight). scorm-again's own beacon is text/plain, which
    # Rails does not parse, so the final state was lost.
    it "stores the final (beacon) commit sent as a JSON body, whole, with no CSRF header" do
      log_in!(user)
      big = state.merge("cmi.suspend_data" => %("quoted"\n) * 6_400) # 64,000 characters
      post scorm_commit_learning_area_path(learning_module.id), params: big.to_json,
           headers: { "CONTENT_TYPE" => "application/json" }, without_csrf_token: true
      expect(response).to have_http_status(:ok)
      expect(user.learning_module_tracks.last.scorm_state).to eq(big)
    end

    it "stores nothing from a text/plain commit (not parsed)" do
      log_in!(user)
      expect do
        post scorm_commit_learning_area_path(learning_module.id), params: state.to_json,
             headers: { "CONTENT_TYPE" => "text/plain" }, without_csrf_token: true
      end.not_to change { user.learning_module_tracks.count }
    end

    it "refuses an urlencoded commit without the token, storing nothing" do
      log_in!(user)
      expect do
        post scorm_commit_learning_area_path(learning_module.id),
             params: URI.encode_www_form(state), headers: { "CONTENT_TYPE" => "application/x-www-form-urlencoded" },
             without_csrf_token: true
      end.not_to change(LearningModuleTrack, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "updates the same track on every later commit (one row per user and module)" do
      log_in!(user)
      commit(learning_module.id)
      expect { commit(learning_module.id, state.merge("cmi.location" => "slide-9")) }
        .not_to change(LearningModuleTrack, :count)
      expect(user.learning_module_tracks.last.scorm_state["cmi.location"]).to eq("slide-9")
    end

    it "stores the state on the track another request created between the lookup and the insert" do
      track = create(:learning_module_track, user: user, learning_module: learning_module)
      log_in!(user)
      calls = 0
      allow(LearningModuleTrack).to receive(:find_by).and_wrap_original do |original, *args, **kwargs|
        (calls += 1) == 1 ? nil : original.call(*args, **kwargs)
      end
      allow_any_instance_of(LearningModuleTrack).to receive(:valid?).and_return(true)

      expect { commit(learning_module.id) }.not_to change(LearningModuleTrack, :count)
      expect(response).to have_http_status(:ok)
      expect(track.reload.scorm_state).to eq(state)
    end

    it "stores every state field the player reports, and its learner preferences" do
      log_in!(user)
      fields = %w[cmi.completion_status cmi.core.lesson_status cmi.exit cmi.location cmi.progress_measure
                  cmi.score.scaled cmi.score.raw cmi.score.min cmi.score.max cmi.session_time cmi.success_status
                  cmi.suspend_data cmi.comments_from_learner]
      preference = { "audio_level" => "1", "language" => "fr", "delivery_speed" => "2", "audio_captioning" => "1" }
      sent = fields.index_with { |field| "value of #{field}" }
                   .merge("learner_preference" => preference.merge("evil" => "x"))

      commit(learning_module.id, sent)

      expect(response).to have_http_status(:ok)
      expect(user.learning_module_tracks.last.scorm_state).to eq(sent.merge("learner_preference" => preference))
    end

    it "accepts suspend data sent as a number" do
      log_in!(user)
      commit(learning_module.id, state.merge("cmi.suspend_data" => 5))
      expect(response).to have_http_status(:ok)
      expect(user.learning_module_tracks.last.scorm_state["cmi.suspend_data"]).to eq(5)
    end

    it "says why a module without a ready package takes no commit" do
      learning_module.update_columns(scorm_prefix: nil, scorm_status: LearningModule.scorm_statuses[:failed])
      log_in!(user)
      commit(learning_module.id)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body).to eq("error" => "SCORM package not ready")
    end

    it "marks the track Completed when the package reports completion_status=completed" do
      log_in!(user)
      commit(learning_module.id, state.merge("cmi.completion_status" => "completed"))
      expect(user.learning_module_tracks.last.status).to eq("completed")
    end

    it "stores a SCORM 1.2 lesson status and marks the track Completed when it is completed or passed" do
      log_in!(user)
      commit(learning_module.id, { "cmi.core.lesson_status" => "passed", "cmi.location" => "end" })
      track = user.learning_module_tracks.last
      expect(track.status).to eq("completed")
      expect(track.scorm_state).to eq("cmi.core.lesson_status" => "passed", "cmi.location" => "end")
    end

    it "keeps the track in progress for a SCORM 1.2 incomplete lesson status" do
      log_in!(user)
      commit(learning_module.id, { "cmi.core.lesson_status" => "incomplete" })
      expect(user.learning_module_tracks.last.status).to eq("in_progress")
    end

    it "does not un-complete a track once completed through the start/completed flow" do
      track = create(:learning_module_track, :completed, user: user, learning_module: learning_module)
      log_in!(user)
      commit(learning_module.id, state)
      expect(track.reload.status).to eq("completed")
    end

    it "never touches another user's track" do
      other_track = create(:learning_module_track, learning_module: learning_module)
      log_in!(user)
      commit(learning_module.id, state.merge("cmi.completion_status" => "completed"))
      expect(other_track.reload.status).to eq("in_progress")
      expect(other_track.scorm_state).to be_nil
    end

    it "answers 404 and stores nothing for an unknown module id" do
      log_in!(user)
      expect { commit(0) }.not_to change(LearningModuleTrack, :count)
      expect(response).to have_http_status(:not_found)
    end

    it "answers 400 (BadRequest) when suspend_data exceeds 64,000 characters and stores nothing" do
      log_in!(user)
      expect { commit(learning_module.id, state.merge("cmi.suspend_data" => "x" * 64_001)) }
        .not_to change(LearningModuleTrack, :count)
      expect(response).to have_http_status(:bad_request)
      expect(error_text).to include("suspend_data exceeds 64k character limit")
    end

    it "accepts a suspend_data of exactly 64,000 characters" do
      log_in!(user)
      commit(learning_module.id, state.merge("cmi.suspend_data" => "x" * 64_000))
      expect(response).to have_http_status(:ok)
    end

    # the learner's own SCORM session reports their completion
    it "records the completion a signed-in user reports for a ready SCORM module" do
      log_in!(user)
      commit(learning_module.id, { "cmi.completion_status" => "completed" })
      expect(user.learning_module_tracks.find_by(learning_module: learning_module)).to be_completed
    end

    it "refuses a commit for a module that has no ready SCORM package, recording nothing" do
      plain = create(:learning_module, training: training, title: "No package")
      log_in!(user)
      expect { commit(plain.id, { "cmi.completion_status" => "completed" }) }
        .not_to change(LearningModuleTrack, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "keeps accepting a learner's progress while a re-extraction of an already extracted package runs" do
      learning_module.update_columns(scorm_status: LearningModule.scorm_statuses[:processing])
      log_in!(user)
      commit(learning_module.id, { "cmi.completion_status" => "completed" })
      expect(response).to have_http_status(:ok)
      expect(user.learning_module_tracks.find_by(learning_module: learning_module)).to be_completed
    end

    it "refuses a commit for a package that has never been extracted" do
      processing = create(:learning_module, :with_scorm_object, training: training, title: "Still processing")
      processing.update_columns(scorm_status: LearningModule.scorm_statuses[:processing])
      log_in!(user)
      expect { commit(processing.id, { "cmi.completion_status" => "completed" }) }
        .not_to change(LearningModuleTrack, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "POST /learning_module_track/completed for an unknown module",
    mutant_expression: "LearningModuleTrackController#completed" do
    it "refuses cleanly and records nothing" do
      sign_in_as(:regular)
      expect { post completed_learning_module_track_index_path(learning_module_id: 0) }
        .not_to change(LearningModuleTrack, :count)
      expect(response).to redirect_to(learning_area_index_path)
      expect(flash[:alert]).to be_present
    end
  end

  describe "POST /learning_module_track/completed for a SCORM module",
    mutant_expression: "LearningModuleTrackController#completed" do
    it "leaves completion to the package itself" do
      user = sign_in_as(:regular)
      scorm = create(:learning_module, :with_scorm_object, training: training, title: "Packaged")
      track = create(:learning_module_track, user: user, learning_module: scorm)
      post completed_learning_module_track_index_path(learning_module_id: scorm.id)
      expect(track.reload.status).to eq("in_progress")
      expect(response).to redirect_to(learning_area_path(scorm.id))
    end
  end

  describe "SCORM extraction state",
           mutant_expression: ["LearningAreaController*", "LearningAreaController#retry_scorm",
                               "LearningModuleTrackController*"] do
    # uploading a package always starts the clock, so set the state after creating
    def packaged(title, status, changed_at: Time.current, **rest)
      create(:learning_module, :with_scorm_object, training: training, title: title).tap do |lm|
        lm.update_columns(scorm_status: LearningModule.scorm_statuses[status], scorm_status_changed_at: changed_at, **rest)
      end
    end

    let!(:scorm) { packaged("Packaged", :pending) }
    let!(:stalled) { packaged("Stalled one", :processing, changed_at: 1.hour.ago) }

    it "keeps polling while a recent extraction is pending" do
      sign_in_as(:regular)
      get learning_area_path(scorm)
      expect(response.body).to include("SCORM package is processing")
      expect(response.body).to include("Turbo.visit")
    end

    it "stops polling and offers staff the reason and a retry once the extraction has stalled" do
      sign_in_as(:admin)
      get learning_area_path(stalled)
      expect(response.body).not_to include("Turbo.visit")
      expect(response.body).not_to include("SCORM package is processing")
      expect(response.body).to include("did not finish")
      expect(response.body).to include(retry_scorm_learning_area_path(stalled))
    end

    # the status column defaults to pending, so a module with no package carries a meaningless one
    [nil, 1.year.ago].each do |changed_at|
      context "for a module with no SCORM package, pending since #{changed_at.inspect}" do
        let!(:plain) do
          create(:learning_module, training: training, title: "Plain module").tap do |lm|
            lm.update_columns(scorm_status: LearningModule.scorm_statuses[:pending], scorm_status_changed_at: changed_at)
          end
        end

        it "shows no stall, no retry and no polling, to a learner or an admin" do
          [:regular, :admin].each do |role|
            sign_in_as(role)
            get learning_area_path(plain)
            expect(response).to have_http_status(:ok)
            expect(response.body).not_to include("Turbo.visit")
            expect(response.body).not_to include("SCORM package is processing")
            expect(response.body).not_to include("not available yet")
            expect(response.body).not_to include("SCORM Extraction")
            expect(response.body).not_to include(retry_scorm_learning_area_path(plain))
          end
        end

        it "shows no extraction state on the edit page" do
          sign_in_as(:admin)
          get edit_learning_area_path(plain)
          expect(response.body).not_to include("SCORM Extraction")
          expect(response.body).not_to include("SCORM package status")
          expect(response.body).not_to include(retry_scorm_learning_area_path(plain))
        end

        it "does not retry, stall or track" do
          expect(plain).not_to be_scorm_stalled
          expect(plain.scorm_problem).to be_nil
          expect(plain).not_to be_scorm_retryable
          expect(plain).not_to be_scorm_trackable
          sign_in_as(:admin)
          expect { post retry_scorm_learning_area_path(plain) }.not_to have_enqueued_job(ExtractScormJob)
          expect(plain.reload.scorm_status).to eq("pending")
        end
      end
    end

    it "tells a learner only that the module is not available yet, with no reason or retry" do
      failed = packaged("Failed one", :failed, scorm_error: "extraction error (RuntimeError)")
      sign_in_as(:regular)
      [stalled, failed].each do |lm|
        get learning_area_path(lm)
        expect(response.body).to include("not available yet")
        expect(response.body).not_to include("did not finish")
        expect(response.body).not_to include("extraction error")
        expect(response.body).not_to include(retry_scorm_learning_area_path(lm))
      end
    end

    it "shows staff the stored reason of a failed extraction" do
      failed = packaged("Failed one", :failed, scorm_error: "no imsmanifest.xml found")
      sign_in_as(:staff)
      get learning_area_path(failed)
      expect(response.body).to include("no imsmanifest.xml found")
    end

    it "shows the state on the edit page with a retry form of its own, outside the edit form" do
      sign_in_as(:admin)
      get edit_learning_area_path(stalled)
      expect(response.body).to include("did not finish")
      doc = Nokogiri::HTML5(response.body)
      retry_form = doc.at_css(%(form[action="#{retry_scorm_learning_area_path(stalled)}"]))
      expect(retry_form).to be_present
      expect(retry_form.ancestors("form")).to be_empty
      expect(retry_form.at_css("button, input[type=submit]")).to be_present
      expect(doc.css(%(form[action="#{learning_area_path(stalled)}"])).first.at_css("form")).to be_nil
    end

    it "queues a fresh extraction when staff retry a stalled package" do
      sign_in_as(:admin)
      expect { post retry_scorm_learning_area_path(stalled) }.to have_enqueued_job(ExtractScormJob).with(stalled.id)
      expect(response).to redirect_to(edit_learning_area_path(stalled))
      stalled.reload
      expect(stalled.scorm_status).to eq("pending")
      expect(stalled).not_to be_scorm_stalled
    end

    it "does not requeue an extraction that is still within its time bound" do
      sign_in_as(:admin)
      expect { post retry_scorm_learning_area_path(scorm) }.not_to have_enqueued_job(ExtractScormJob)
      expect(scorm.reload.scorm_status).to eq("pending")
    end

    it "says when a retry is queued" do
      sign_in_as(:admin)
      post retry_scorm_learning_area_path(stalled)
      expect([flash[:notice], flash[:alert]]).to eq([I18n.t("learning_area.flash.retry_queued"), nil])
    end

    it "says when a retry is refused" do
      sign_in_as(:admin)
      post retry_scorm_learning_area_path(scorm)
      expect([flash[:notice], flash[:alert]]).to eq([nil, I18n.t("learning_area.flash.retry_refused")])
    end

    it "keeps the retry to admins" do
      sign_in_as(:staff)
      expect { post retry_scorm_learning_area_path(stalled) }.not_to have_enqueued_job(ExtractScormJob)
      expect(stalled.reload.scorm_status).to eq("processing")
    end
  end
end
