# frozen_string_literal: true

require "rails_helper"

# The person dropdowns on the admin and staff pages: which users are offered, how each option is
# labelled and in what order (by name ignoring case, then by id).
RSpec.describe "Dropdowns of people on admin and staff pages", type: :request do
  include SpacesSpecHelpers

  let!(:signed_in) { sign_in_as(:admin, name: "Mmm Signed In") }
  let!(:admin_low) { create(:user, :admin, name: "alice admin") }
  let!(:admin_up) { create(:user, :admin, name: "Bob Admin") }
  let!(:staff_low) { create(:user, :staff, name: "carol staff") }
  let!(:staff_up) { create(:user, :staff, name: "Dave Staff") }
  let!(:regular) { create(:user, :regular_user, name: "Eve Regular") }
  let!(:space) { create(:space) }

  def options(selector)
    Nokogiri::HTML(response.body).css("#{selector} option").map { |o| [o.text.strip, o["value"]] }
  end

  def supervisor_prompt = [[I18n.t("admin_pages.keys.choose_supervisor"), ""]]

  def pairs(*users) = users.map { |u| [u.name, u.id.to_s] }

  let(:admins_in_order) { pairs(admin_low, admin_up, signed_in).sort_by { |name, id| [name.downcase, id.to_i] } }
  let(:staff_in_order) do
    pairs(admin_low, admin_up, signed_in, staff_low, staff_up).sort_by { |name, id| [name.downcase, id.to_i] }
  end

  it "offers the admins as space managers after the select prompt" do
    get edit_admin_space_path(space)
    prompt = [[I18n.t("admin_area.spaces.edit.select_admin"), "-1"]]
    expect(options("#space-manager-select")).to eq(prompt + admins_in_order)
  end

  it "offers the admins as supervisors on the new key form" do
    get new_admin_key_path
    expect(options("#supervisor-select")).to eq(supervisor_prompt + admins_in_order)
  end

  it "offers the admins as supervisors on the edit key form" do
    key = create(:key, :regular_key_type, :inventory_status, space: space, number: 6)
    get edit_admin_key_path(key)
    expect(options("#supervisor-select")).to eq(supervisor_prompt + admins_in_order)
  end

  context "on the assign key page" do
    let(:key) { create(:key, :regular_key_type, :inventory_status, space: space, number: 7) }

    it "offers the admins as supervisors" do
      get admin_key_assign_path(key)
      expect(options("#supervisor-select")).to eq(supervisor_prompt + admins_in_order)
    end

    it "offers staff and admins as holders, labelled with their key request" do
      get admin_key_assign_path(key)
      offered = options("#key-request-select")
      expect(offered.first.last).to eq("")
      expect(offered.drop(1).map(&:last)).to eq(staff_in_order.map(&:last))
      first_names = ->(rows) { rows.map { |label, _| label.split.first } }
      expect(first_names.call(offered.drop(1))).to eq(first_names.call(staff_in_order))
      expect(offered.map(&:last)).not_to include(regular.id.to_s)
    end
  end

  context "on the staff training session pages" do
    let!(:trainer) { create(:user, :staff, name: "Zed Trainer") }
    let(:training) { create(:training, spaces: [space]) }
    let(:record) { create(:training_session, user: trainer, training: training, space: space, level: "Beginner") }
    let(:staff_all) do
      (staff_in_order + pairs(trainer)).sort_by { |name, id| [name.downcase, id.to_i] }
    end

    it "offers staff and admins as instructors on the new form" do
      get new_staff_training_session_path
      expect(options("select[name='user_id']")).to eq([["Select instructor", ""]] + staff_all)
    end

    it "offers staff and admins as replacement trainers on the session page" do
      get staff_training_session_path(record)
      expect(options("select[name='changed_params[user_id]']")).to eq([["Change trainer", ""]] + staff_all)
    end
  end
end
