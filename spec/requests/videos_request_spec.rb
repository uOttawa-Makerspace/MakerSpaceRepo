# frozen_string_literal: true

require "rails_helper"

# Chunk 16: VideosController + the ActiveStorage direct-upload endpoint that
# videos/new, proficient_projects/show (order item files) and the learning
# module form (SCORM zip) post to.
#
# VideosController gates: signed_in (DevelopmentProgramsController#grant_access)
# then grant_access_admin (non-admin -> "/" with an alert). Server-side
# validation: Video validates the attached blobs' declared content type
# (video/mp4, avi, mov, quicktime), no size cap.
RSpec.describe "Videos and direct uploads (HTTP contract)",
  type: :request,
  mutant_expression: ["VideosController*", "StockFileGuard*"] do
  include ContentSpecHelpers

  let!(:project) { create(:proficient_project, title: "Video project") }

  # Mimics what the browser's DirectUpload does: creates the blob row via the
  # app's endpoint contract, then the bytes land in the service without any
  # server-side identification (identify: false).
  # Leading bytes of a real mp4 (ftyp box): the Video validation sniffs the content
  MP4_BYTES = "\x00\x00\x00\x18ftypmp42".b + ("\x00" * 30)

  def direct_blob(filename:, content_type:, content: MP4_BYTES)
    blob = ActiveStorage::Blob.create_before_direct_upload!(
      filename: filename, byte_size: content.bytesize,
      checksum: OpenSSL::Digest::MD5.base64digest(content), content_type: content_type
    )
    blob.upload(StringIO.new(content), identify: false)
    blob
  end

  def video_params(blobs, **over)
    { video: { proficient_project_id: project.id, video: blobs.map(&:signed_id) }.merge(over) }
  end

  describe "gates",
    mutant_expression: [
      "VideosController#index",
      "VideosController#new",
      "VideosController#create",
      "VideosController#destroy",
    ] do
    it "sends a guest to login on every action" do
      get videos_path
      expect(response).to redirect_to(login_path(back_to: "/videos"))
      get new_video_path
      expect(response.location).to include("/login")
      expect { post videos_path, params: video_params([direct_blob(filename: "a.mp4", content_type: "video/mp4")]) }
        .not_to change(Video, :count)
    end

    %i[regular staff].each do |role|
      it "#{role} is redirected to / with an alert and nothing is written" do
        video = create(:video, :with_video, proficient_project: project)
        content_sign_in_as(role)
        get videos_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
        get new_video_path
        expect(response).to redirect_to(root_path)
        expect { post videos_path, params: video_params([direct_blob(filename: "a.mp4", content_type: "video/mp4")]) }
          .not_to change(Video, :count)
        expect { delete video_path(video), params: { video_id: video.video.first.id } }.not_to change(Video, :count)
        expect(video.reload.video).to be_attached
      end
    end
  end

  describe "as admin" do
    before { content_sign_in_as(:admin) }

    it "renders index and new",
      mutant_expression: ["VideosController#index", "VideosController#new"] do
      create(:video, :with_video, proficient_project: project)
      get videos_path
      expect(response).to have_http_status(:ok)
      get new_video_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("direct_upload") # file field wired for ActiveStorage direct upload (data-direct-upload-url)
    end

    it "offers the learning modules in their set order", mutant_expression: "VideosController#new" do
      %w[Third First Second].each { |title| create(:learning_module, title: title) }
      { "First" => 1, "Second" => 2, "Third" => 3 }.each do |title, order|
        LearningModule.find_by!(title: title).update_columns(order: order)
      end

      get new_video_path

      offered = response.parsed_body.css("#select_module_id option").map(&:text)
      expect(offered).to eq(["Choose a Module...", "First", "Second", "Third"])
    end

    it "creates a video from direct-upload signed ids and marks it processed",
      mutant_expression: "VideosController#create" do
      blob = direct_blob(filename: "clip.mp4", content_type: "video/mp4")
      expect { post videos_path, params: video_params([blob]) }.to change(Video, :count).by(1)
      v = Video.last
      expect(v.processed).to be(true)
      expect(v.proficient_project_id).to eq(project.id)
      expect(v.video.map(&:blob)).to eq([blob])
      expect(response).to redirect_to(videos_path)
      expect(flash[:notice]).to eq("Video Uploaded")
    end

    # The row cannot be made to refuse its own save with real data after the first save, so the second write is
    # stubbed on the instance the controller builds: a created video must not depend on a second write.
    it "marks the video processed in the one write that creates it",
      mutant_expression: "VideosController#create" do
      blob = direct_blob(filename: "clip.mp4", content_type: "video/mp4")
      allow(Video).to receive(:new).and_wrap_original do |original, *args|
        original.call(*args).tap { |built| allow(built).to receive(:update).and_return(false) }
      end

      post videos_path, params: video_params([blob])

      expect(Video.last.processed).to be(true)
    end

    it "refuses a video with no project or module, and one with both",
      mutant_expression: "VideosController#create" do
      blob = direct_blob(filename: "a.mp4", content_type: "video/mp4")
      mod = create(:learning_module)
      expect { post videos_path, params: video_params([blob], proficient_project_id: "") }.not_to change(Video, :count)
      expect(response).to redirect_to(new_video_path)
      expect { post videos_path, params: video_params([blob], learning_module_id: mod.id) }.not_to change(Video, :count)
      expect(response).to redirect_to(new_video_path)
    end

    it "also accepts a classic multipart upload",
      mutant_expression: "VideosController#create" do
      expect do
        post videos_path, params: { video: { proficient_project_id: project.id, video: [FilesTestHelper.mp4] } }
      end.to change(Video, :count).by(1)
      expect(Video.last.video.first.filename.to_s).to eq("1sec.mp4")
    end

    it "rejects a declared non-video content type server-side (redirects to new with an alert)",
      mutant_expression: "VideosController#create" do
      blob = direct_blob(filename: "evil.exe", content_type: "application/x-msdownload", content: "MZ" * 100)
      expect { post videos_path, params: video_params([blob]) }.not_to change(Video, :count)
      expect(response).to redirect_to(new_video_path)
      expect(flash[:alert]).to start_with("The video was not uploaded. Video file should be one of")
    end

    # the bytes must sniff as a video; the declared type and filename no longer decide
    it "refuses bytes that are not a video even when declared video/mp4 and named .mp4",
      mutant_expression: "VideosController#create" do
      blob = direct_blob(filename: "malware.mp4", content_type: "video/mp4", content: "plain text bytes" * 1000)
      expect { post videos_path, params: video_params([blob]) }.not_to change(Video, :count)
      expect(response).to redirect_to(new_video_path)
    end

    it "accepts real mp4, mov and avi bytes",
      mutant_expression: "VideosController#create" do
      mp4 = "\x00\x00\x00\x18ftypmp42".b + ("\x00" * 30)
      mov = "\x00\x00\x00\x14ftypqt  ".b + ("\x00" * 30)
      avi = "RIFF\x00\x00\x00\x00AVI LIST".b + ("\x00" * 30)
      blobs = [["a.mp4", "video/mp4", mp4], ["b.mov", "video/quicktime", mov], ["c.avi", "video/avi", avi]].map do |n, t, c|
        direct_blob(filename: n, content_type: t, content: c)
      end
      expect { post videos_path, params: video_params(blobs) }.to change(Video, :count).by(1)
      expect(Video.last.video.count).to eq(3)
    end

    it "refuses a video over the size cap",
      mutant_expression: "VideosController#create" do
      stub_const("Video::MAX_VIDEO_SIZE", 10.bytes)
      blob = direct_blob(filename: "clip.mp4", content_type: "video/mp4", content: MP4_BYTES)
      expect { post videos_path, params: video_params([blob]) }.not_to change(Video, :count)
    end

    it "does sniff identifiable content: an executable declared video/mp4 is refused",
      mutant_expression: "VideosController#create" do
      blob = direct_blob(filename: "malware.mp4", content_type: "video/mp4", content: "MZ" * 1000)
      expect { post videos_path, params: video_params([blob]) }.not_to change(Video, :count)
      expect(response).to redirect_to(new_video_path)
    end

    it "lists a video that belongs to a learning module",
      mutant_expression: "VideosController#create" do
      blob = direct_blob(filename: "clip.mp4", content_type: "video/mp4")
      mod = create(:learning_module)
      expect { post videos_path, params: { video: { learning_module_id: mod.id, video: [blob.signed_id] } } }.to change(Video, :count).by(1)
      expect(Video.last.proficient_project_id).to be_nil
      get videos_path
      expect(response).to have_http_status(:ok)
    end

    it "redirects with the parameter_missing alert when the video root is absent",
      mutant_expression: "VideosController#create" do
      post videos_path, params: {}
      expect(response).to redirect_to(root_path)
    end

    it "destroys one attachment and the Video row once it has none left",
      mutant_expression: ["VideosController#destroy", "VideosController#set_video", "Video#remove_file"] do
      video = create(:video, :with_video, proficient_project: project)
      att = video.video.first
      expect { delete video_path(video), params: { video_id: att.id } }.to change(Video, :count).by(-1)
      expect(response).to redirect_to(videos_path)
      expect(flash[:notice]).to eq("Video Deleted.")
      expect(ActiveStorage::Attachment.exists?(att.id)).to be(false)
    end

    it "removes the file itself once the video is deleted",
      mutant_expression: ["VideosController#destroy", "VideosController#set_video", "Video#remove_file"] do
      video = create(:video, :with_video, proficient_project: project)
      blob = video.video.first.blob
      perform_enqueued_jobs { delete video_path(video), params: { video_id: video.video.first.id } }
      expect(ActiveStorage::Blob.exists?(blob.id)).to be(false)
    end

    # The row cannot be made to refuse a delete with real data, so the refusal is stubbed on the instance the
    # controller loads: a refused delete must leave the file in place, not remove it first.
    it "keeps the file and the video, and says so, when the video cannot be deleted",
      mutant_expression: ["VideosController#destroy", "VideosController#set_video", "Video#remove_file"] do
      video = create(:video, :with_video, proficient_project: project)
      blob = video.video.first.blob
      allow(Video).to receive(:find).and_call_original
      allow(Video).to receive(:find).with(video.id.to_s).and_return(video)
      allow(video).to receive(:destroy).and_return(false)

      perform_enqueued_jobs { delete video_path(video), params: { video_id: video.video.first.id } }

      expect(ActiveStorage::Blob.exists?(blob.id)).to be(true)
      expect(blob.service.exist?(blob.key)).to be(true)
      expect(Video.find_by(id: video.id)&.video).to be_attached
      expect(response).to redirect_to(videos_path)
      expect(flash[:alert]).to eq(I18n.t("errors.videos.not_deleted"))
    end

    it "keeps the Video row while other attachments remain",
      mutant_expression: ["VideosController#destroy", "VideosController#set_video", "Video#remove_file"] do
      video = create(:video, proficient_project: project)
      video.video.attach([direct_blob(filename: "a.mp4", content_type: "video/mp4"), direct_blob(filename: "b.mp4", content_type: "video/mp4")])
      delete video_path(video), params: { video_id: video.video.first.id }
      expect(Video.exists?(video.id)).to be(true)
      expect(video.reload.video.count).to eq(1)
    end

    it "says the file was deleted when one of several files is taken away",
      mutant_expression: ["VideosController#destroy", "Video#remove_file"] do
      video = create(:video, proficient_project: project)
      blobs = %w[a b].map { |name| direct_blob(filename: "#{name}.mp4", content_type: "video/mp4") }
      video.video.attach(blobs)
      delete video_path(video), params: { video_id: video.video.first.id }
      expect(response).to redirect_to(videos_path)
      expect(flash[:notice]).to eq("Video Deleted.")
      expect(flash[:alert]).to be_nil
    end

    it "404s when no attachment id is given and keeps the video",
      mutant_expression: ["VideosController#destroy", "Video#remove_file"] do
      video = create(:video, :with_video, proficient_project: project)
      delete video_path(video)
      expect(response).to have_http_status(:not_found)
      expect(video.reload.video).to be_attached
    end

    it "404s when the attachment id belongs to another video",
      mutant_expression: ["VideosController#destroy", "VideosController#set_video", "Video#remove_file"] do
      video = create(:video, :with_video, proficient_project: project)
      other = create(:video, :with_video, proficient_project: project)
      delete video_path(video), params: { video_id: other.video.first.id }
      expect(response).to have_http_status(:not_found)
      expect(other.reload.video).to be_attached
    end

    it "has no download route: 404 (route removed)" do
      video = create(:video, :with_video, proficient_project: project)
      get "/videos/#{video.id}/download/1sec.mp4"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "ActiveStorage direct uploads endpoint (authenticated stock controller)",
    mutant_expression: ["StockFileGuard*", "DirectUploadAuthentication*"] do
    let(:payload) do
      { blob: { filename: "x.bin", content_type: "application/x-msdownload", byte_size: 4,
                checksum: OpenSSL::Digest::MD5.base64digest("abcd") } }
    end

    # the stock controller now requires a signed-in user (session or JWT)
    it "refuses a GUEST: 401 and no blob row is created" do
      expect { post rails_direct_uploads_path, params: payload, as: :json }.not_to change(ActiveStorage::Blob, :count)
      expect(response).to have_http_status(:unauthorized)
    end

    it "does not pin the reloadable ApplicationHelper into the engine controller" do
      # Compared with Object: a top-level `include ApplicationHelper` in another spec leaks
      # into Object (and so into every ancestor chain) for the whole run; only an include
      # made by the controller or its concern would add it beyond that.
      leaked = Object.include?(ApplicationHelper)
      expect(ActiveStorage::DirectUploadsController.include?(ApplicationHelper)).to eq(leaked)
      expect(DirectUploadAuthentication.include?(ApplicationHelper)).to be(false)
      own = ActiveStorage::DirectUploadsController.ancestors.take_while { |m| m != ActionController::Base }
      expect(own).not_to include(ApplicationHelper)
    end

    it "does not use ApplicationHelper#signed_in? for the sign-in check" do
      token = csrf_token # from a page, before signed_in? is made to raise
      allow_any_instance_of(ApplicationHelper).to receive(:signed_in?).and_raise("ApplicationHelper#signed_in? must not be used here")
      post rails_direct_uploads_path, params: payload, as: :json, headers: { "X-CSRF-Token" => token }
      expect(response).to have_http_status(:unauthorized)
    end

    it "refuses an expired JWT" do
      user = create(:user, :volunteer_with_dev_program)
      token = JWT.encode({ user_id: user.id, exp: 1.hour.ago.to_i }, Rails.application.credentials.secret_key_base, "HS256")
      post rails_direct_uploads_path, params: payload, as: :json, headers: { "Authorization" => "Bearer #{token}" }
      expect(response).to have_http_status(:unauthorized)
    end

    it "refuses an invalid JWT" do
      expect do
        post rails_direct_uploads_path, params: payload, as: :json, headers: { "Authorization" => "Bearer not.a.token" }
      end.not_to change(ActiveStorage::Blob, :count)
      expect(response).to have_http_status(:unauthorized)
    end

    describe "revoked or deactivated callers" do
      let(:member) { create(:user, :volunteer_with_dev_program) }

      def bearer_for(user, **claims)
        token = JWT.encode({ user_id: user.id, exp: 1.hour.from_now.to_i }.merge(claims),
                           Rails.application.credentials.secret_key_base, "HS256")
        { "Authorization" => "Bearer #{token}" }
      end

      def admin_toggle_lock!(target)
        admin = User.where(role: "admin").first || create(:user, :admin)
        sess = open_session
        sess.post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
        sess.put toggle_lock_user_admin_users_path, params: { id: target.id }
      end

      def upload!(headers = {})
        expect { post rails_direct_uploads_path, params: payload, as: :json, headers: headers }
          .not_to change(ActiveStorage::Blob, :count)
      end

      it "refuses a JWT whose ver is stale (password changed since)" do
        headers = bearer_for(member, ver: 0)
        member.update_columns(token_version: 1)
        upload!(headers)
        expect(response).to have_http_status(:unauthorized)
      end

      it "accepts a JWT with the current ver, and a pre-deploy JWT without ver for a version-0 user" do
        [bearer_for(member, ver: 0), bearer_for(member)].each do |headers|
          post rails_direct_uploads_path, params: payload, as: :json, headers: headers
          expect(response).to have_http_status(:ok)
        end
      end

      it "refuses a JWT of an inactive user" do
        headers = bearer_for(member, ver: 0)
        User.unscoped.where(id: member.id).update_all(deactivated_at: Time.current)
        upload!(headers)
        expect(response).to have_http_status(:unauthorized)
      end

      it "refuses a JWT of an admin-locked user" do
        headers = bearer_for(member, ver: 0)
        admin_toggle_lock!(member)
        upload!(headers)
        expect(response).to have_http_status(:unauthorized)
      end

      it "refuses a JWT of a soft-deleted user" do
        headers = bearer_for(member, ver: 0)
        member.update_columns(deleted: true)
        upload!(headers)
        expect(response).to have_http_status(:unauthorized)
      end

      it "refuses a cookie session opened before a password change" do
        content_login!(member)
        member.update_columns(token_version: 1)
        upload!
        expect(response).to have_http_status(:unauthorized)
      end

      it "refuses a cookie session idle for more than 72 hours, as every page does" do
        content_login!(member)
        travel 73.hours do
          upload!
          expect(response).to have_http_status(:unauthorized)
        end
      end

      it "accepts a cookie session idle for less than 72 hours" do
        content_login!(member)
        travel 71.hours do
          post rails_direct_uploads_path, params: payload, as: :json
          expect(response).to have_http_status(:ok)
        end
      end

      it "accepts a cookie session during a timed (brute-force) lockout" do
        content_login!(member)
        member.update_columns(locked: true, locked_until: 4.minutes.from_now)
        post rails_direct_uploads_path, params: payload, as: :json
        expect(response).to have_http_status(:ok)
      end

      it "refuses a cookie session of a user admin-locked afterwards" do
        content_login!(member)
        admin_toggle_lock!(member)
        upload!
        expect(response).to have_http_status(:unauthorized)
      end

      it "refuses a cookie session of a user soft-deleted afterwards" do
        content_login!(member)
        member.update_columns(deleted: true)
        upload!
        expect(response).to have_http_status(:unauthorized)
      end

      it "refuses a cookie session of a user deactivated afterwards" do
        content_login!(member)
        User.unscoped.where(id: member.id).update_all(deactivated_at: Time.current)
        upload!
        expect(response).to have_http_status(:unauthorized)
      end
    end

    it "issues a signed upload target to a signed-in user" do
      content_login!(create(:user, :volunteer_with_dev_program))
      expect { post rails_direct_uploads_path, params: payload, as: :json }.to change(ActiveStorage::Blob, :count).by(1)
      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body.keys).to include("signed_id", "direct_upload")
      expect(body["direct_upload"]["url"]).to be_present
    end

    it "issues a signed upload target to a bearer-JWT caller" do
      user = create(:user, :volunteer_with_dev_program)
      token = JWT.encode({ user_id: user.id }, Rails.application.credentials.secret_key_base, "HS256")
      expect do
        post rails_direct_uploads_path, params: payload, as: :json, headers: { "Authorization" => "Bearer #{token}" }
      end.to change(ActiveStorage::Blob, :count).by(1)
      expect(response).to have_http_status(:ok)
    end

    it "refuses a declared size over the cap (413) even when signed in" do
      content_login!(create(:user, :volunteer_with_dev_program))
      big = payload.deep_merge(blob: { byte_size: DirectUploadAuthentication::MAX_BYTE_SIZE + 1 })
      expect { post rails_direct_uploads_path, params: big, as: :json }.not_to change(ActiveStorage::Blob, :count)
      expect(response).to have_http_status(:content_too_large)
    end

    it "refuses a byte_size that is not a plain integer, so the cap cannot be dodged by formatting" do
      content_login!(create(:user, :volunteer_with_dev_program))
      ["5000000000.0", " 5000000000", "5e9", "abc", "0x10"].each do |bad|
        expect { post rails_direct_uploads_path, params: payload.deep_merge(blob: { byte_size: bad }), as: :json }
          .not_to change(ActiveStorage::Blob, :count)
        expect([413, 422]).to include(response.status), bad
      end
    end

    it "rejects a payload without a checksum or byte_size (blob validations)" do
      content_login!(create(:user, :volunteer_with_dev_program))
      post rails_direct_uploads_path, params: { blob: { filename: "x.bin" } }, as: :json
      expect(response.status).to be >= 400
    end
  end

  describe "order item submission files (proficient_projects/show direct upload)",
    mutant_expression: "ProficientProjectsController#complete_project" do
    let(:buyer) { create(:user, :volunteer_with_dev_program) }

    it "validates declared content type on the order item: an executable is refused, a pdf accepted" do
      order = create(:order, :completed, user_id: buyer.id)
      oi = create(:order_item, order: order, proficient_project: project)
      content_login!(buyer)
      bad = direct_blob(filename: "evil.exe", content_type: "application/x-msdownload", content: "MZ" * 100)
      put complete_project_proficient_projects_path, params: { id: project.id, order_item: { user_comments: "x", files: [bad.signed_id] } }
      expect(flash[:alert]).to start_with("#{I18n.t("errors.shop.projects.submit_invalid")} ")
      expect(oi.reload.status).to eq("In progress")
      good = direct_blob(filename: "ok.pdf", content_type: "application/pdf", content: "%PDF-1.4\n")
      put complete_project_proficient_projects_path, params: { id: project.id, order_item: { user_comments: "x", files: [good.signed_id] } }
      expect(oi.reload.status).to eq("Waiting for approval")
    end
  end
end
