require "rails_helper"

RSpec.describe Admin::CertificationsController, type: :controller do
  before(:each) do
    @admin = create(:user, :admin)
    @certification = create(:certification)
  end

  before(:each) { session[:user_id] = @admin.id }

  describe "GET /demotions" do
    context "logged as admin" do
      it "should return 200 response" do
        get :demotions
        expect(response).to have_http_status(:success)
        expect(@controller.instance_variable_get(:@demotions).count).to eq(
          Certification.inactive.count
        )
      end
    end

    context "logged as regular user" do
      it "should redirect user to root" do
        user = create(:user, :regular_user)
        session[:user_id] = user.id
        get :demotions
        expect(response).to redirect_to root_path
      end
    end
  end

  describe "GET /show" do
    it "opens the certification of a soft-deleted user" do
      @certification.user.soft_delete!
      get :show, params: { id: @certification.id }
      expect(response).to have_http_status(:success)
      expect(@controller.instance_variable_get(:@earner)).to eq(@certification.user)
    end
  end

  describe "GET /show without a user" do
    it "is not found" do
      @certification.update_columns(user_id: nil)
      get :show, params: { id: @certification.id }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "without a user" do
    before { @certification.update_columns(user_id: nil) }

    it "does not update (demote or reinstate) the certification" do
      patch :update, params: { id: @certification.id, certification: { active: false, demotion_reason: "x" } }
      expect(response).to have_http_status(:not_found)
      expect(Certification.unscoped.find(@certification.id).active).to be(true)
    end

    it "does not open the demote modal" do
      get :open_modal, params: { id: @certification.id }, xhr: true, format: :js
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "PATCH /update" do
    context "logged as admin" do
      it "should update the certification (demote) and return to the user profile" do
        patch :update,
              params: {
                id: @certification.id,
                certification: {
                  active: false
                }
              }
        expect(response).to redirect_to user_path(@certification.user.username)
        expect(
          Certification.unscoped.find(@certification.id).demotion_staff
        ).to eq(@admin)
        expect(Certification.unscoped.find(@certification.id).active).to eq(
          false
        )
        expect(flash[:notice]).to eq("Action completed.")
      end

      it "should update the certification (reinstate) and return to the demotions" do
        patch :update,
              params: {
                id: @certification.id,
                certification: {
                  active: true
                }
              }
        expect(response).to redirect_to demotions_admin_certifications_path
        expect(Certification.unscoped.find(@certification.id).active).to eq(
          true
        )
        expect(flash[:notice]).to eq("Action completed.")
      end

      it "writes the exact flag message on demotion and clears it on restore" do
        patch :update, params: { id: @certification.id, certification: { active: false, demotion_reason: "Unsafe" } }
        user = @certification.user.reload
        name = @certification.training.localized_name
        expect(user.flag_message).to eq("; This user was demoted in '#{name}' because 'Unsafe'")
        expect(user.flagged).to be(true)

        patch :update, params: { id: @certification.id, certification: { active: true } }
        expect(user.reload.flag_message).to eq("")
        expect(user.flagged).to be(false)
      end

      it "keeps the user's other flag sentences and the flag when a demotion is cleared" do
        user = @certification.user
        user.update!(flag_message: "Left a machine running", flagged: true)
        patch :update, params: { id: @certification.id, certification: { active: false, demotion_reason: "Unsafe" } }
        patch :update, params: { id: @certification.id, certification: { active: true } }

        expect(user.reload).to have_attributes(flag_message: "Left a machine running", flagged: true)
      end

      it "demotes and flags a user whose record fails an unrelated validation" do
        legacy = build(:user, name: "Bad <name>").tap { |user| user.save(validate: false) }
        @certification.update!(user: legacy)
        patch :update, params: { id: @certification.id, certification: { active: false, demotion_reason: "Unsafe" } }
        expect(Certification.unscoped.find(@certification.id).active).to be(false)
        expect(@certification.user.reload.flagged).to be(true)
        expect(flash[:notice]).to eq("Action completed.")
      end

      context "when the trainee was dropped, certified again, and an admin restores the old row" do
        let(:old) { @certification }
        let!(:current) do
          old.update!(active: false, demotion_reason: Certification::TRAINER_REMOVED_REASON, demotion_staff: @admin)
          create(:certification, user: old.user, training_session: old.training_session, level: old.level)
        end

        it "refuses the restore and changes nothing" do
          patch :update, params: { id: old.id, certification: { active: true } }
          expect(response).to redirect_to demotions_admin_certifications_path
          expect(flash[:alert]).to eq(I18n.t("errors.admin.certifications.restore_duplicate"))
          expect(Certification.unscoped.find(old.id).active).to be(false)
          expect(old.user.certifications.reload.pluck(:id)).to eq([current.id])
        end

        it "restores the old row once the newer one is deactivated" do
          current.deactivate(@admin)
          patch :update, params: { id: old.id, certification: { active: true } }
          expect(Certification.unscoped.find(old.id).active).to be(true)
          expect(flash[:notice]).to eq("Action completed.")
        end
      end
    end
  end

  describe "DELETE /destroy" do
    context "logged as admin" do
      it "should destroy the training" do
        expect { delete :destroy, params: { id: @certification.id } }.to change(
          Certification.unscoped,
          :count
        ).by(-1)
        expect(response).to redirect_to demotions_admin_certifications_path
        expect(flash[:notice]).to eq(
          "Certification deleted. This action can't be undone"
        )
      end
    end
  end

end
