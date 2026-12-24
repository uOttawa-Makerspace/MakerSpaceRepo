# frozen_string_literal: true

require "rails_helper"

# The locker pages that name the renter and the approver of a rental, when that account has since been deleted.
RSpec.describe "Deleted renters and approvers on the locker pages", type: :request do
  let(:admin) { create(:user, :admin) }
  let(:renter) { create(:user, :regular_user, username: "rentergone", name: "Renter Gone") }
  let(:approver) { create(:user, :staff, username: "approvergone", name: "Approver Gone") }
  let!(:rental) { create(:locker_rental, :active, rented_by: renter, decided_by: approver, owned_until: 2.days.ago) }

  before do
    allow(LockerOption).to receive(:locker_product_info).and_return({ variants: {} })
  end

  def delete_account(user)
    User.where(id: user.id).update_all(deleted: true)
  end

  def page_for(viewer, path)
    sign_in(viewer)
    get path
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def sign_in(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
  end

  describe "the locker's page" do
    it "marks a deleted renter, in the line about who has it and in its history" do
      delete_account(renter)

      page = page_for(admin, locker_path(rental.locker))

      expect(page.css("span.text-muted.ms-2").text).to include("rentergone (deleted account)")
      expect(page.css(".list-group-item-action strong").text).to eq("rentergone (deleted account)")
      expect(page.css("a[href='#{user_path('rentergone')}']")).to be_empty
    end

    it "links a live renter in the line about who has it, and names them in its history" do
      page = page_for(admin, locker_path(rental.locker))

      expect(page.css("span.text-muted.ms-2 a[href='#{user_path('rentergone')}']").text).to eq("rentergone")
      expect(page.css(".list-group-item-action strong").text).to eq("rentergone")
    end
  end

  describe "the expired rentals" do
    it "marks a deleted renter, with no link to the profile" do
      delete_account(renter)

      page = page_for(admin, expired_locker_rentals_path)

      expect(page.css("tbody tr td:nth-child(2)").text.strip).to eq("rentergone (deleted account)")
      expect(page.css("tbody tr td:nth-child(2) a")).to be_empty
    end

    it "links a live renter to their profile" do
      page = page_for(admin, expired_locker_rentals_path)

      expect(page.css("tbody tr td:nth-child(2) a[href='#{user_path('rentergone')}']").text).to eq("rentergone")
    end
  end

  describe "the rental's page" do
    def approver_row(page)
      page.css("li.list-group-item").find { |item| item.text.include?(I18n.t("lockers.approved_by")) }
    end

    it "keeps the approver's row for staff when that account is deleted, marked and without a link" do
      delete_account(approver)

      row = approver_row(page_for(admin, locker_rental_path(rental)))

      expect(row.text.squish).to eq("#{I18n.t('lockers.approved_by')} Approver Gone (deleted account)")
      expect(row.css("a")).to be_empty
    end

    it "tells the renter only that the approver's account is deleted" do
      delete_account(approver)

      row = approver_row(page_for(renter, locker_rental_path(rental)))

      expect(row.text.squish).to eq("#{I18n.t('lockers.approved_by')} #{I18n.t('users.deleted_user')}")
    end

    it "links a live approver to their profile" do
      row = approver_row(page_for(admin, locker_rental_path(rental)))

      expect(row.css("a[href='#{user_path('approvergone')}']").text).to eq("Approver Gone")
    end
  end
end
