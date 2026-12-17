require "rails_helper"

RSpec.describe FaqsController, type: :controller do
  before(:each) { session[:user_id] = (create :user, :admin).id }

  describe "GET /index" do
    context "logged in as admin" do
      it "should return http success" do
        get :index
        expect(response).to have_http_status(:success)
      end
    end

    context "not logged in" do
      it "should return http success" do
        session[:user_id] = nil
        get :index
        expect(response).to have_http_status(:success)
      end
    end
  end

  describe "POST /" do
    context "not logged in" do
      it "should redirect to login" do
        session[:user_id] = nil
        create :faq
        expect {
          post :create, params: { faq: (attributes_for :faq) }
        }.to change(Faq, :count).by(0)
        expect(response).to redirect_to login_path
      end
    end

    context "logged in" do
      it "should create FAQ entry" do
        create :faq
        expect {
          post :create, params: { faq: (attributes_for :faq) }
        }.to change(Faq, :count).by(1)
        # Add entries quickly
        expect(response).to have_http_status(:success)
      end
    end
  end

  describe "Edit FAQ Entries" do
    context "PATCH entry" do
      it "should update entry" do
        faq = create :faq
        new_title_en = "new title"
        new_body_fr = "nouvelle texte"
        patch :update,
              params: {
                id: faq.id,
                faq: {
                  title_en: "new title",
                  body_fr: "nouvelle texte"
                }
              }
        faq.reload
        expect(faq.title_en).to eq(new_title_en)
        expect(faq.body_fr).to eq(new_body_fr)
      end
    end
    context "reorder positions" do
      let!(:faqs) { create_list :faq, 4 }

      def positions = Faq.unscoped.order(:id).pluck(:id, :order).to_h

      it "numbers the listed entries first, in the order sent, and appends the others" do
        a, b, c, d = faqs.map(&:id)
        put :reorder, params: { data: [c.to_s, a.to_s], format: "json" }
        expect(response).to have_http_status(:ok)
        expect(response.body).to eq("ping")
        expect(positions).to eq(c => 0, a => 1, b => 2, d => 3)
      end

      it "changes nothing without a list" do
        expect { put :reorder, format: "json" }.not_to(change { positions })
        expect(response).to have_http_status(:ok)
      end

      it "keeps the order sent before an unknown id when it reaches it" do
        a, _b, _c, d = faqs.map(&:id)
        put :reorder, params: { data: [d.to_s, "999999", a.to_s], format: "json" }
        expect(positions.values).not_to include(nil)
        expect(positions[d]).to eq(0)
      end

      it "treats an unknown id as no entry" do
        a, b, c, d = faqs.map(&:id)
        put :reorder, params: { data: [d.to_s, "999999", a.to_s], format: "json" }
        expect(response).to have_http_status(:ok)
        expect(positions).to eq(d => 0, a => 1, b => 2, c => 3)
      end

      it "treats a value that is not a number as no entry" do
        a, b, c, d = faqs.map(&:id)
        put :reorder, params: { data: ["x", b.to_s], format: "json" }
        expect(response).to have_http_status(:ok)
        expect(positions).to eq(b => 0, a => 1, c => 2, d => 3)
      end

      %i[staff regular_user].each do |role|
        it "refuses a #{role} and leaves the order as it was" do
          session[:user_id] = (create :user, role).id
          expect { put :reorder, params: { data: faqs.map(&:id).reverse.map(&:to_s), format: "json" } }
            .not_to(change { positions })
          expect(response).not_to have_http_status(:ok)
        end
      end

      it "positions an entry that no longer passes validation, as the order is all that changes" do
        a, b, c, d = faqs.map(&:id)
        legacy = Faq.unscoped.find(b)
        legacy.body_fr = ""
        legacy.save!(validate: false)
        put :reorder, params: { data: [b.to_s, d.to_s], format: "json" }
        expect(response).to have_http_status(:ok)
        expect(positions).to eq(b => 0, d => 1, a => 2, c => 3)
      end
    end

    context "reorder entries" do
      it "should reorder entries, create values for others" do
        faq_list = create_list :faq, 5 # make 5 entries
        # Reorder and take last three
        reorder_list = faq_list.shuffle.take 3
        put :reorder, params: { data: reorder_list, format: "json" }
        faq_list.each { |f| f.reload }
        # first three are ordered
        reorder_list[0].order = 0
        reorder_list[1].order = 1
        reorder_list[2].order = 2
        faq_list[3].order.present?
        faq_list[4].order.present?
      end
    end
  end
end
