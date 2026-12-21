# frozen_string_literal: true

require "rails_helper"

RSpec.describe Orders::CancellationsController, type: :controller do
  def sign_in_as(user)
    session[:user_id] = user.id
    session[:expires_at] = Time.zone.now + 10_000
  end

  describe "#create" do
    it "redirects non-admins to the root_path and changes nothing" do
      sign_in_as(create(:user, :volunteer_with_dev_program))
      order = create(:order, :completed)
      post :create, params: { order_id: order.id }
      expect(response).to redirect_to root_path
      expect(flash[:alert]).to eq("You can't perform this action")
      expect(order.reload.cancelled_at).to be_nil
    end

    it "cancels the order and keeps it" do
      admin = create(:user, :admin)
      sign_in_as(admin)
      order = create(:order, :completed, user_id: admin.id)
      expect { post :create, params: { order_id: order.id } }.not_to change(Order, :count)
      expect(response).to redirect_to orders_path
      expect(flash[:notice]).to eq("The order was cancelled and its CCs were given back to the user.")
      expect(order.reload.cancelled_by).to eq(admin)
    end

    it "cancels an order with an awarded badge item and leaves the item and the certification" do
      admin = create(:user, :admin)
      sign_in_as(admin)
      item = create(:order_item, :awarded_with_badge)
      item.order.update!(user_id: admin.id, status: :completed)
      expect { post :create, params: { order_id: item.order_id } }
        .to not_change(OrderItem, :count).and not_change(Certification, :count)
      expect(item.order.reload).to be_cancelled
    end
  end
end
