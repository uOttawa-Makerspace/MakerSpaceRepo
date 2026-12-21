# frozen_string_literal: true

require 'rails_helper'

RSpec.describe RfidController, type: :controller do
  # Essential for testing sidekiq/active_job logic with queue_adapter = :test
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  before :each do
    @user = create(:user, :regular_user)
    # Reuse this tier to prevent creating it multiple times
    @tier = create(
      :membership_tier,
      title_en: 'Faculty membership',
      title_fr: 'Adhésion de la faculté',
      internal_price: 0,
      external_price: 0,
      duration: 4.months.to_i
    )
  end

  before :each do
    session[:user_id] = @user.id
  end

  describe 'POST /card_number' do
    context 'creates rfid' do
      let(:pi_reader) { create(:pi_reader) }
      let(:rfid_attributes) { FactoryBot.attributes_for(:rfid) }

      # What a reader tap reports for a card owner with no membership, certification or safety sheet
      let(:default_user_status) do
        {
          has_membership: false,
          has_shop_fundamentals: false,
          signed_consent_form: false
        }
      end

      it 'should create an rfid and render json ok' do
        rfid_params = {
          rfid: rfid_attributes[:card_number],
          mac_address: pi_reader.pi_mac_address
        }
        expect {
          post :card_number, params: rfid_params, format: :json
        }.to change(Rfid, :count).by(1)
        actual = JSON.parse(response.body, symbolize_names: true)
        expected = { new_rfid: 'Temporary RFID created' }
        expect(actual).to eq(expected)
      end

      it 'should not create rfid and should sign in RFID' do
        existing_rfid = create(:rfid, mac_address: pi_reader.pi_mac_address)
        rfid_params = {
          rfid: existing_rfid.card_number,
          mac_address: existing_rfid.mac_address
        }
        expect {
          post :card_number, params: rfid_params, format: :json
        }.to change(Rfid, :count).by(0)
        actual = JSON.parse(response.body, symbolize_names: true)
        expected = default_user_status.merge(success: 'RFID sign in')
        expect(actual).to eq(expected)
      end

      it 'should not create rfid and should sign in RFID with Space ID (staff only)' do
        staff = create(:user, :staff)
        StaffSpace.create!(user: staff, space: pi_reader.space)
        session[:user_id] = staff.id
        existing_rfid = create(:rfid, mac_address: pi_reader.pi_mac_address)
        rfid_params = {
          rfid: existing_rfid.card_number,
          space_id: pi_reader.space_id
        }
        expect {
          post :card_number, params: rfid_params, format: :json
        }.to change(Rfid, :count).by(0)
        actual = JSON.parse(response.body, symbolize_names: true)
        expected = { success: 'RFID sign in' }
        expect(actual).to eq(expected)
      end

      it 'should not create rfid and should MOT sign in RFID without Mac Address or Space ID (staff session)' do
        session[:user_id] = create(:user, :staff).id
        existing_rfid = create(:rfid, mac_address: pi_reader.pi_mac_address)
        rfid_params = { rfid: existing_rfid.card_number }
        expect {
          post :card_number, params: rfid_params, format: :json
        }.to change(Rfid, :count).by(0)
        actual = JSON.parse(response.body, symbolize_names: true)
        expected = { new_rfid: 'Error, missing space_id or mac_address param' }
        expect(actual).to eq(expected)
      end

      it 'should not create rfid and should sign in RFID (already exists check)' do
        # Note: creates a new RFID but no user attached
        existing_rfid = create(:rfid, mac_address: pi_reader.pi_mac_address, user: nil)
        rfid_params = {
          rfid: existing_rfid.card_number,
          mac_address: existing_rfid.mac_address
        }
        expect {
          post :card_number, params: rfid_params, format: :json
        }.to change(Rfid, :count).by(0)
        actual = JSON.parse(response.body, symbolize_names: true)
        expected = { error: 'Temporary RFID already exists' }
        expect(actual).to eq(expected)
      end

      it 'should not create rfid and should sign in RFID and sign out' do
        existing_rfid = create(:rfid, mac_address: pi_reader.pi_mac_address)
        rfid_params = {
          rfid: existing_rfid.card_number,
          mac_address: existing_rfid.mac_address
        }
        
        # Sign In
        post :card_number, params: rfid_params, format: :json
        expect(JSON.parse(response.body, symbolize_names: true)).to eq(
          default_user_status.merge(success: 'RFID sign in')
        )
        
        # Sign Out
        travel(RfidTap::REPEAT_WINDOW + 1.second)
        post :card_number, params: rfid_params, format: :json
        expect(JSON.parse(response.body, symbolize_names: true)).to eq(
          default_user_status.merge(success: 'RFID sign out')
        )
      end

      it 'should not create rfid and should sign in RFID at one pi and sign out at other pi' do
        sign_in_pi = pi_reader 
        sign_out_pi = create(:pi_reader, space: sign_in_pi.space)
        
        existing_rfid = create(:rfid, mac_address: sign_in_pi.pi_mac_address)
        
        sign_in_rfid_params = {
          rfid: existing_rfid.card_number,
          mac_address: sign_in_pi.pi_mac_address
        }
        
        post :card_number, params: sign_in_rfid_params, format: :json
        expect(JSON.parse(response.body, symbolize_names: true)).to eq(
          default_user_status.merge(success: 'RFID sign in')
        )
        
        sign_out_rfid_params = {
          rfid: existing_rfid.card_number,
          mac_address: sign_out_pi.pi_mac_address
        }
        
        travel(RfidTap::REPEAT_WINDOW + 1.second)
        post :card_number, params: sign_out_rfid_params, format: :json
        expect(JSON.parse(response.body, symbolize_names: true)).to eq(
          default_user_status.merge(success: 'RFID sign out')
        )
      end

      # Temporary RFID Multi-box
      it 'should create an rfid and should sign in rfid ' do
        sign_in_pi = pi_reader
        sign_out_pi = create(:pi_reader, space: sign_in_pi.space)
        
        sign_in_rfid_params = {
          rfid: rfid_attributes[:card_number],
          mac_address: sign_in_pi.pi_mac_address
        }
        
        expect {
          post :card_number, params: sign_in_rfid_params, format: :json
        }.to change(Rfid, :count).by(1)
        
        expect(JSON.parse(response.body, symbolize_names: true)).to eq({ new_rfid: 'Temporary RFID created' })
        
        sign_out_rfid_params = {
          rfid: rfid_attributes[:card_number],
          mac_address: sign_out_pi.pi_mac_address
        }
        
        expect {
          post :card_number, params: sign_out_rfid_params, format: :json
        }.to change(Rfid, :count).by(0)
        
        expect(JSON.parse(response.body, symbolize_names: true)).to eq({ error: 'Temporary RFID already exists' })
      end
    end

    context 'creates memberships' do
      before :each do
        @pi_reader = create(:pi_reader) 
      end

      it 'should create a faculty membership for an engineering student' do
        @rfid = create(:rfid, mac_address: @pi_reader.pi_mac_address, user: create(:user, :student))
        @rfid_params = {
          rfid: @rfid[:card_number],
          mac_address: @rfid[:mac_address]
        }
        user = @rfid.user
        
        expect {
          perform_enqueued_jobs { post :card_number, params: @rfid_params }
        }.to change { user.reload.active_membership }.to be_present
      end

      it 'should not create a membership for non-engineering students' do
        @rfid = create(:rfid, mac_address: @pi_reader.pi_mac_address, user: create(:user, :student, :non_engineering))
        @rfid_params = {
          rfid: @rfid[:card_number],
          mac_address: @rfid[:mac_address]
        }
        user = @rfid.user
        
        perform_enqueued_jobs { post :card_number, params: @rfid_params }
        
        expect(user.reload.active_membership).to be_blank
      end

      it "should revoke membership for students if they're no longer eligible" do
        @rfid = create(:rfid, mac_address: @pi_reader.pi_mac_address, user: create(:user, :student))
        @rfid_params = {
          rfid: @rfid[:card_number],
          mac_address: @rfid[:mac_address]
        }
        user = @rfid.user

        # 1. Sign In (Grant Membership)
        perform_enqueued_jobs do
          post :card_number, params: @rfid_params
        end
        expect(user.reload.has_active_membership?).to be true

        # 2. Make User Ineligible
        user.update(faculty: 'Social Sciences')

        # 3. Sign Out
        travel(RfidTap::REPEAT_WINDOW + 1.second)
        post :card_number, params: @rfid_params
        expect(response).to have_http_status :success
        travel(1.second) # time is frozen after travel: let the sign out time pass

        # 4. Sign In Again (Revoke Membership)
        perform_enqueued_jobs do
          post :card_number, params: @rfid_params
        end
        
        expect(response).to have_http_status :success
        expect(user.reload.has_active_membership?).to be false
      end
    end
  end
end