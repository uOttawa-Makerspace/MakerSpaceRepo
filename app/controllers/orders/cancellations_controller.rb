# frozen_string_literal: true

# POST /orders/:order_id/cancellation: an admin cancels a completed order (Order#cancel!). Nothing is deleted;
# the CCs the order cost are given back with new rows.
module Orders
  class CancellationsController < DevelopmentProgramsController
    before_action :with_development_header

    def create
      order = Order.find(params[:order_id])
      authorize!(order, :cancellable_by?)
      return if performed?

      outcome = order.cancel!(by: current_user)
      if outcome == :not_completed
        flash[:alert] = t("orders.cancellation.not_completed")
      else
        flash[:notice] = t("orders.cancellation.#{outcome}")
      end
      redirect_to orders_path
    end

    private

    def authorization_denied
      flash[:alert] = "You can't perform this action"
      redirect_back(fallback_location: root_path)
    end
  end
end
