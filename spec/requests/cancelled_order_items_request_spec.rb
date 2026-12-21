# frozen_string_literal: true

require "rails_helper"

# A cancelled order's purchase was refunded, so its items can no longer be approved or revoked, and the staff
# requests page no longer lists them.
RSpec.describe "Items of a cancelled order",
               type: :request,
               mutant_expression: ["ProficientProjectsController*", "OrderItemsController#revoke"] do
  include ContentSpecHelpers

  let(:training) { create(:training, skill: create(:skill, name: "Technical")) }
  let(:project) { create(:proficient_project, training: training, title: "Cancelled widget") }
  let(:buyer) { create(:user, :volunteer_with_dev_program) }
  let(:order) { create(:order, :completed, user_id: buyer.id) }
  let!(:item) { create(:order_item, order: order, proficient_project: project, status: "Waiting for approval") }
  let(:certifications) { Certification.unscoped.where(user_id: buyer.id) }

  before do
    ActionMailer::Base.deliveries.clear
    content_sign_in_as(:admin)
  end

  def cancel_order
    post order_cancellation_path(order)
    expect(order.reload).to be_cancelled
  end

  def approve
    post approve_project_proficient_projects_path, params: { oi_id: item.id, order_item: { admin_comments: "ok" } }
  end

  it "is not listed on the requests page, while a standing order's item is" do
    other_project = create(:proficient_project, training: training, title: "Standing widget")
    standing = create(:order_item, order: create(:order, :completed, user_id: buyer.id),
                                   proficient_project: other_project, status: "Waiting for approval")
    cancel_order
    get requests_proficient_projects_path
    expect(response.body).to include("Standing widget")
    expect(response.body).not_to include("Cancelled widget")
    expect(standing.reload.status).to eq("Waiting for approval")
  end

  it "cannot be approved: no badge, no mail, the item stays as it was" do
    cancel_order
    expect { approve }.not_to(change { [certifications.count, ProficientProjectSession.count] })
    expect(flash[:alert]).to eq(I18n.t("errors.shop.projects.order_cancelled"))
    expect(item.reload.status).to eq("Waiting for approval")
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it "cannot be revoked from the requests page: the item stays as it was, no mail" do
    cancel_order
    post revoke_project_proficient_projects_path, params: { oi_id: item.id, order_item: { admin_comments: "no" } }
    expect(flash[:alert]).to eq(I18n.t("errors.shop.projects.order_cancelled"))
    expect(item.reload.status).to eq("Waiting for approval")
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it "cannot have an awarded badge revoked through it: the item and the certification stay" do
    approve
    cancel_order
    post order_item_revoke_path(item)
    expect(flash[:alert]).to include("cancelled")
    expect(item.reload.status).to eq("Awarded")
    expect(certifications.where(active: true).count).to eq(1)
  end
end
