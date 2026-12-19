require "rails_helper"

# Chunk 15: KioskController. A kiosk is a browser left logged in as a staff
# or admin user; there is no device token. Everything is gated by
# `current_user.staff? || current_user.admin?`; guests are sent to the sign-in page and regular users are
# bounced to root with "You cannot access this area.". Once in, the kiosk lets
# the session holder sign ANY user (looked up by username or email, no password)
# in or out of any space.
RSpec.describe "Kiosks", type: :request, mutant_expression: "KioskController*" do
  let!(:space) { create(:space) }
  let(:visitor) { create(:user, :regular_user) }

  # Staff work only in the spaces they are assigned to; admins in any.
  def sign_in_assigned(role)
    sign_in_as(role).tap { |user| StaffSpace.create!(user: user, space: space) if role == :staff }
  end

  def expect_bounced
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq("You don't have access to that page.")
  end

  describe "auth matrix" do
    {
      "GET /kiosk" => -> { get kiosk_index_path },
      "GET /kiosk/:id" => -> { get kiosk_path(space.id) },
      "GET /kiosk/:id/edit" => -> { get edit_kiosk_path(space.id) },
      "POST /kiosk/:id/sign_email" => -> { post kiosk_sign_email_path(space.id), params: { visitor: visitor.username, entering: "true" } }
    }.each do |label, action|
      %i[regular volunteer].each do |role|
        it "#{label} bounces a #{role}" do
          sign_in_as(role)
          instance_exec(&action)
          expect_bounced
        end
      end
    end

    it "GET /kiosk sends a guest to the sign-in page, remembering the page" do
      get kiosk_index_path
      expect(response).to redirect_to(login_path(back_to: kiosk_index_path))
    end

    it "GET /kiosk/:id and its edit page send a guest to the sign-in page" do
      get kiosk_path(space.id)
      expect(response).to redirect_to(login_path(back_to: kiosk_path(space.id)))
      get edit_kiosk_path(space.id)
      expect(response).to redirect_to(login_path(back_to: edit_kiosk_path(space.id)))
    end

    it "does not create a lab session for a guest posting sign_email" do
      expect { post kiosk_sign_email_path(space.id), params: { visitor: visitor.username, entering: "true" } }.not_to change(LabSession, :count)
    end

    %i[staff admin].each do |role|
      it "lets #{role} open index, show and edit" do
        sign_in_assigned(role)
        get kiosk_index_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(space.name)
        get kiosk_path(space.id)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Welcome to #{space.name}")
        expect(response.body).to include(kiosk_sign_email_path(space.id))
        get edit_kiosk_path(space.id)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe "a space the staff member is not assigned to" do
    let!(:elsewhere) { create(:space) }
    let(:staff) { sign_in_assigned(:staff) }

    it "lists every space for staff and for an admin" do
      staff
      get kiosk_index_path
      expect(response.body).to include(space.name, elsewhere.name)
      sign_in_as(:admin)
      get kiosk_index_path
      expect(response.body).to include(space.name, elsewhere.name)
    end

    it "lets staff open its kiosk page and sign people in and out there" do
      staff
      get kiosk_path(elsewhere.id)
      expect(response).to have_http_status(:ok)
      expect { post kiosk_sign_email_path(elsewhere.id), params: { visitor: visitor.username, entering: "true" } }
        .to change { LabSession.where(user: visitor, space: elsewhere).active.count }.by(1)
      post kiosk_sign_email_path(elsewhere.id), params: { visitor: visitor.username, leaving: "true" }
      expect(LabSession.where(user: visitor, space: elsewhere).active.count).to eq(0)
    end

    it "lets an admin with no assignments open it and sign people in" do
      sign_in_as(:admin)
      get kiosk_path(elsewhere.id)
      expect(response).to have_http_status(:ok)
      expect { post kiosk_sign_email_path(elsewhere.id), params: { visitor: visitor.username, entering: "true" } }.to change(LabSession, :count).by(1)
    end
  end

  # Every staff member and admin may work in every space today (User#can_work_in?), so a refusal is reached
  # only when that rule narrows. These pin what the kiosk does then: send the user back to the space list with
  # the message, and change nothing.
  describe "a space the user may not work in", mutant_expression: "KioskController#refuse_space" do
    let(:refusal) { I18n.t("errors.staff.space_not_assigned") }

    before do
      sign_in_assigned(:staff)
      allow_any_instance_of(User).to receive(:can_work_in?).and_return(false)
    end

    it "sends the user from the kiosk page back to the space list with the message" do
      get kiosk_path(space.id)
      expect(response).to redirect_to(kiosk_index_path)
      expect(flash[:alert]).to eq(refusal)
    end

    it "signs nobody in or out and sends the user back to the space list with the message" do
      expect { post kiosk_sign_email_path(space.id), params: { visitor: visitor.username, entering: "true" } }
        .not_to change(LabSession, :count)
      expect(response).to redirect_to(kiosk_index_path)
      expect(flash[:alert]).to eq(refusal)
    end
  end

  describe "GET /kiosk/:id", mutant_expression: "KioskController#show" do
    it "redirects to the kiosk index for an unknown space" do
      sign_in_assigned(:staff)
      get kiosk_path(0)
      expect(response).to redirect_to(kiosk_index_path)
    end

    it "renders without a layout (full html document of its own)" do
      sign_in_assigned(:staff)
      get kiosk_path(space.id)
      expect(response.body).to include("<title>#{space.name} Kiosk</title>")
      expect(response.body).not_to include("navbar-expand-xl")
    end
  end

  describe "POST /kiosk/:id/sign_email", mutant_expression: "KioskController#sign_email" do
    before { sign_in_assigned(:staff) }

    it "signs a visitor in by username with a 6 hour session and redirects to the kiosk" do
      freeze_time
      expect { post kiosk_sign_email_path(space.id), params: { visitor: visitor.username, entering: "true" } }.to change(LabSession, :count).by(1)
      expect(response).to redirect_to(kiosk_path(space.id))
      expect(flash[:notice]).to eq("Signing in to #{space.name}, hello #{visitor.name}")
      ls = LabSession.last
      expect(ls).to have_attributes(user_id: visitor.id, space_id: space.id, sign_in_time: Time.current, sign_out_time: 6.hours.from_now)
    end

    it "signs a visitor in by email" do
      post kiosk_sign_email_path(space.id), params: { visitor: visitor.email, entering: "true" }
      expect(LabSession.last.user_id).to eq(visitor.id)
    end

    it "does not create a second session while one is active, but still flashes a welcome" do
      post kiosk_sign_email_path(space.id), params: { visitor: visitor.username, entering: "true" }
      expect { post kiosk_sign_email_path(space.id), params: { visitor: visitor.username, entering: "true" } }.not_to change(LabSession, :count)
      expect(flash[:notice]).to eq("Signing in to #{space.name}, hello #{visitor.name}")
    end

    it "signs a visitor out by ending the active session now" do
      post kiosk_sign_email_path(space.id), params: { visitor: visitor.username, entering: "true" }
      post kiosk_sign_email_path(space.id), params: { visitor: visitor.username, leaving: "true" }
      expect(response).to redirect_to(kiosk_path(space.id))
      expect(flash[:notice]).to eq("Signing out from #{space.name}, bye #{visitor.name}")
      expect(LabSession.where(user: visitor).active).to be_empty
    end

    it "ends every active session the visitor has in the space and logs one row" do
      2.times { LabSession.create!(user: visitor, space: space, sign_in_time: 1.hour.ago, sign_out_time: 5.hours.from_now) }
      expect { post kiosk_sign_email_path(space.id), params: { visitor: visitor.username, leaving: "true" } }.to change(KioskSignEvent, :count).by(1)
      expect(LabSession.where(user: visitor, space: space).active).to be_empty
    end

    it "flashes a sign-out notice even when there was nothing to end" do
      expect { post kiosk_sign_email_path(space.id), params: { visitor: visitor.username, leaving: "true" } }.not_to change(LabSession, :count)
      expect(flash[:notice]).to eq("Signing out from #{space.name}, bye #{visitor.name}")
    end

    it "does nothing and redirects back with a notice-less flash when neither entering nor leaving is sent" do
      expect { post kiosk_sign_email_path(space.id), params: { visitor: visitor.username } }.not_to change(LabSession, :count)
      expect(response).to redirect_to(kiosk_path(space.id))
      expect(flash[:notice]).to be_nil
    end

    it "alerts for an unknown visitor" do
      post kiosk_sign_email_path(space.id), params: { visitor: "nobody-here", entering: "true" }
      expect(response).to redirect_to(kiosk_path(space.id))
      expect(flash[:alert]).to eq("User not found")
    end

    # sign_email returns after `head :unprocessable_content` for an unknown space (no DoubleRenderError)
    it "answers 422 and creates nothing for an unknown space" do
      expect { post kiosk_sign_email_path(0), params: { visitor: visitor.username, entering: "true" } }.not_to change(LabSession, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to be_empty
    end

    it "answers 422 and ends no session when leaving an unknown space" do
      post kiosk_sign_email_path(0), params: { visitor: visitor.username, leaving: "true" }
      expect(response).to have_http_status(:unprocessable_content)
    end

    # kiosk sign-in is done by a staff session: it signs the user named by username into a space
    it "signs an admin in by username without any credential check" do
      admin = create(:user, :admin)
      post kiosk_sign_email_path(space.id), params: { visitor: admin.username, entering: "true" }
      expect(LabSession.where(user: admin).active.count).to eq(1)
    end

    describe "sign-in log", mutant_expression: "KioskController#sign_email" do
      let!(:staff) { sign_in_assigned(:staff) }

      def post_sign(visitor_param, action, space_id: space.id)
        post kiosk_sign_email_path(space_id), params: { visitor: visitor_param, action => "true" }
      end

      it "logs a sign-in with the kiosk account, visitor, space and time" do
        freeze_time do
          expect { post_sign(visitor.username, :entering) }.to change(KioskSignEvent, :count).by(1)
          expect(KioskSignEvent.last).to have_attributes(
            actor_id: staff.id, visitor_id: visitor.id, space_id: space.id, action: "sign_in", created_at: Time.zone.now
          )
        end
      end

      it "logs a sign-out only when a session was ended" do
        post_sign(visitor.username, :entering)
        expect { post_sign(visitor.username, :leaving) }.to change(KioskSignEvent, :count).by(1)
        expect(KioskSignEvent.newest_first.first).to have_attributes(actor_id: staff.id, visitor_id: visitor.id, action: "sign_out")
        expect { post_sign(visitor.username, :leaving) }.not_to change(KioskSignEvent, :count)
      end

      it "logs nothing when the visitor was already signed in, for an unknown visitor or space, or with no action" do
        post_sign(visitor.username, :entering)
        expect do
          post_sign(visitor.username, :entering)
          post_sign("nobody-here", :entering)
          post_sign(visitor.username, :entering, space_id: 0)
          post kiosk_sign_email_path(space.id), params: { visitor: visitor.username }
        end.not_to change(KioskSignEvent, :count)
      end

      it "logs nothing when the session cannot be saved" do
        allow(LabSession).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)
        expect { KioskSignEvent.sign_in(actor: staff, visitor: visitor, space: space) }.to raise_error(ActiveRecord::RecordInvalid)
        expect(KioskSignEvent.count).to eq(0)
      end

      it "refuses to update or delete a logged row" do
        event = KioskSignEvent.create!(actor: staff, visitor: visitor, space: space, action: "sign_in", created_at: Time.zone.now)
        expect { event.update!(action: "sign_out") }.to raise_error(ActiveRecord::ReadOnlyRecord)
        expect { event.destroy }.to raise_error(ActiveRecord::ReadOnlyRecord)
      end
    end
  end

  describe "GET /kiosk space list order" do
    it "lists the spaces by name, not creation order, with each space's id as the link target" do
      zulu = create(:space, name: "Zulu Lab")
      alpha = create(:space, name: "Alpha Lab")
      sign_in_as(:admin)
      get kiosk_index_path
      names = Nokogiri::HTML(response.body).text
      expect(names.index("Alpha Lab")).to be < names.index("Zulu Lab")
      expect(response.body).to include(kiosk_path(alpha.id), kiosk_path(zulu.id))
    end
  end
end
