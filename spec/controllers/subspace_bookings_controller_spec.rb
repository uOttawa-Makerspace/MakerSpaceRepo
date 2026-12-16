require "rails_helper"
require "rspec/mocks/standalone"
RSpec.describe SubSpaceBookingController, :booking_clock, type: :controller do
  before(:each) do
    create(:booking_status, :pending)
    create(:booking_status, :approved)
    create(:booking_status, :rejected)
  end
  before(:each) do
    @space = create(:space)
    @subspace = create(:sub_space, space: @space)
    @user = create(:user, :regular_user)
    session[:user_id] = @user.id
    session[:expires_at] = DateTime.tomorrow.end_of_day
    @user.booking_approval = true
    @user.save
  end

  describe "GET /bookings" do
    context "get bookings" do
      it "should return a 200" do
        get :bookings, params: { room: @subspace.id }
        expect(response).to have_http_status(:success)
      end
      it "should return a 200 and list of bookings for the subspace" do
        create(:sub_space_booking, sub_space: @subspace, user: @user)
        get :bookings, params: { room: @subspace.id }
        expect(JSON.parse(response.body).length).to eq(1)
      end

      it "should return a 200 and list of bookings for the subspace and only that subspace" do
        create(:sub_space_booking, sub_space: @subspace, user: @user)
        @other_space = create(:space)
        @other_subspace = create(:sub_space, space: @other_space)
        @other_booking =
          create(:sub_space_booking, sub_space: @other_subspace, user: @user)
        get :bookings, params: { room: @subspace.id }
        expect(JSON.parse(response.body).length).to eq(1)
      end
    end
  end

  describe "PUT/decline" do
    context "decline booking" do
      it "should return 302 and notify the user they are not permitted" do
        @user = create(:user, :regular_user)
        booking = create(:sub_space_booking, sub_space: @subspace, user: @user)
        put :decline, params: { sub_space_booking_id: booking.id }
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end

      it "should return 302 and decline the booking" do
        @user = create(:user, :admin)
        session[:user_id] = @user.id
        booking = create(:sub_space_booking, sub_space: @subspace, user: @user)
        put :decline, params: { sub_space_booking_id: booking.id }
        expect(flash[:notice]).to eq(
          "Booking for #{booking.sub_space.name} declined successfully."
        )
        get :bookings, params: { room: @subspace.id }
        expect(JSON.parse(response.body).length).to eq(0)
      end
    end
  end

  describe "PUT/approve" do
    context "approve booking" do
      it "should return 302 and notify the user they are not permitted" do
        @user = create(:user, :regular_user)
        booking = create(:sub_space_booking, sub_space: @subspace, user: @user)
        put :approve, params: { sub_space_booking_id: booking.id }
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end
      it "should return 302 and approve the booking" do
        @user = create(:user, :admin)
        session[:user_id] = @user.id
        booking = create(:sub_space_booking, sub_space: @subspace, user: create(:user, :regular_user))
        put :approve, params: { sub_space_booking_id: booking.id }
        expect(flash[:notice]).to eq(
          "Booking for #{booking.sub_space.name} approved successfully."
        )
        get :bookings, params: { room: @subspace.id }
        expect(JSON.parse(response.body).length).to eq(1)
      end

      it "should send confirmation email when approving a booking" do
        @user = create(:user, :admin)
        session[:user_id] = @user.id
        booking = create(:sub_space_booking, sub_space: @subspace, user: create(:user, :regular_user))
        
        ActionMailer::Base.deliveries.clear
        perform_enqueued_jobs do
          put :approve, params: { sub_space_booking_id: booking.id }
        end

        expect(ActionMailer::Base.deliveries.size).to eq(1)
        mail = ActionMailer::Base.deliveries.last
        expect(mail.to).to eq([booking.user.email])
        expect(mail.subject).to eq("Booking approved")
      end
    end
  end

  describe "PUT/request_access" do
    context "user requests booking access" do
      before { @user.update!(booking_approval: false) }

      it "creates a pending request when a reason is provided", :perform_jobs do
        expect {
          put :request_access,
              params: { identity: "Other", comments: "Need access" }
        }.to change { ActionMailer::Base.deliveries.count }.by(1)

        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("Access request submitted successfully.")
        uba = UserBookingApproval.find_by(user: @user)
        expect(uba.approved).to be(false)
        expect(uba.identity).to eq("Other")
        expect(uba.comments).to eq("Need access")
      end

      it "doesn't create a request when the reason is missing" do
        put :request_access, params: { identity: "Other" }

        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(
          "Please provide a reason for booking access."
        )
        expect(UserBookingApproval.where(user: @user)).to be_empty
      end

      it "doesn't create another request if one already exists" do
        2.times do
          put :request_access,
              params: { identity: "Other", comments: "Need access" }
        end

        expect(flash[:alert]).to eq("You have already requested access.")
        expect(UserBookingApproval.where(user: @user).count).to eq(1)
      end
    end
  end

  describe "PUT/bulk_approve_access" do
    context "admin bulk approves selected access requests" do
      it "completes approval even if the request identity is missing or invalid" do
        @user = create(:user, :admin)
        session[:user_id] = @user.id
        request_user = create(:user)
        uba = UserBookingApproval.new(
          user: request_user,
          date: Time.now,
          comments: "Need access",
          approved: false,
          identity: nil
        )
        uba.save(validate: false)

        put :bulk_approve_access,
            params: { user_booking_approval_ids: [uba.id] }

        expect(response).to redirect_to(
          sub_space_booking_index_path(anchor: "booking-admin-tab")
        )
        expect(flash[:notice]).to eq(
          "All selected access requests approved successfully."
        )
        uba.reload
        expect(uba.approved).to be(true)
        expect(uba.staff_id).to eq(@user.id)
        expect(uba.identity).to eq("Other")
      end
    end
  end

  describe "PUT/approve_access" do
    context "admin permits access for a selected user" do
      before(:each) do
        @user = create(:user, :admin)
        session[:user_id] = @user.id
        @request_user = create(:user)
      end

      it "creates the approval when no identity is provided" do
        put :approve_access, params: { user_id: @request_user.id }

        expect(response).to redirect_to(
          sub_space_booking_index_path(anchor: "booking-admin-tab")
        )
        expect(flash[:notice]).to eq("Access granted successfully.")
        uba = UserBookingApproval.find_by(user: @request_user)
        expect(uba.approved).to be(true)
        expect(uba.staff_id).to eq(@user.id)
        expect(uba.identity).to eq("Other")
        expect(@request_user.reload.booking_approval).to be(true)
      end

      it "doesn't create a duplicate approval when permitted twice" do
        2.times do
          put :approve_access, params: { user_id: @request_user.id }
        end

        expect(UserBookingApproval.where(user: @request_user).count).to eq(1)
        expect(@request_user.reload.booking_approval).to be(true)
      end

      it "does nothing when the user is already approved" do
        put :approve_access, params: { user_id: @request_user.id }
        uba = UserBookingApproval.find_by(user: @request_user)
        approved_at = uba.updated_at

        expect {
          put :approve_access, params: { user_id: @request_user.id }
        }.not_to change { ActionMailer::Base.deliveries.count }

        expect(response).to redirect_to(
          sub_space_booking_index_path(anchor: "booking-admin-tab")
        )
        expect(flash[:notice]).to eq(
          "#{@request_user.name} already has booking access."
        )
        expect(uba.reload.updated_at).to eq(approved_at)
        expect(UserBookingApproval.where(user: @request_user).count).to eq(1)
      end

      it "approves the user's existing pending request instead of creating a new one" do
        pending_request =
          UserBookingApproval.create!(
            user: @request_user,
            date: Time.now,
            comments: "Need access",
            approved: false,
            identity: "Staff"
          )

        put :approve_access, params: { user_id: @request_user.id }

        expect(UserBookingApproval.where(user: @request_user).count).to eq(1)
        pending_request.reload
        expect(pending_request.approved).to be(true)
        expect(pending_request.staff_id).to eq(@user.id)
        expect(pending_request.identity).to eq("Staff")
        expect(@request_user.reload.booking_approval).to be(true)
      end
    end
  end

  describe "PUT/bulk_approve_decline" do
    context "create some bookings" do
      it "should create some bookings" do
        post :create,
             params: {
               sub_space_booking: {
                 sub_space_id: @subspace.id,
                 start_time: DateTime.now + 1.hour,
                 end_time: DateTime.now + 2.hour,
                 name: Faker::Lorem.word,
                 description: Faker::Lorem.sentence,
                 recurring: true,
                 blocking: false,
                 recurring_end: DateTime.now + 2.weeks, # 1 now + 2 later
                 recurring_frequency: "weekly"
               }
             },
             as: :json # json so booleans dont get quoted
        expect(SubSpaceBooking.all.count).to eq(3)
        expect(response).to have_http_status(:success)
        get :bookings, params: { room: @subspace.id }
        expect(JSON.parse(response.body).length).to eq(3)

        booking_ids = SubSpaceBooking.order(:id).pluck(:id)
        # a regular user cannot bulk approve; staff can
        statuses_before =
          SubSpaceBooking.where(id: booking_ids).order(:id).map { |b| b.booking_status_id }
        %w[approve decline].each do |bulk_status|
          put :bulk_approve_decline,
              params: { bulk_status: bulk_status, sub_space_booking_ids: booking_ids }
          # the create above was sent as JSON and the format carries over in this controller spec, so the staff
          # gate answers these as JSON requests
          expect(response).to have_http_status(:forbidden)
        end
        expect(
          SubSpaceBooking.where(id: booking_ids).order(:id).map { |b| b.booking_status_id }
        ).to eq(statuses_before)
        @user.update_column(:role, "staff")
        # someone else must approve: the bookings belong to another user from here on
        SubSpaceBooking.where(id: booking_ids).update_all(user_id: create(:user, :regular_user).id)
        SubSpaceBooking.where(id: booking_ids).each do |b|
          b.change_status!(BookingStatus.pending)
        end
        # approve first two
        first_two_ids = booking_ids.first(2)
        put :bulk_approve_decline,
            params: {
              bulk_status: "approve",
              sub_space_booking_ids: first_two_ids
            }
        first_two_ids.each do |b_id|
          expect(
            SubSpaceBooking
              .find(b_id)
              .booking_status_id
          ).to eq(BookingStatus.approved.id)

          #decline the last one
          last_id = booking_ids.last
          put :bulk_approve_decline,
              params: {
                bulk_status: "decline",
                sub_space_booking_ids: [last_id]
              }
          expect(
            SubSpaceBooking
              .find(last_id)
              .booking_status_id
          ).to eq(BookingStatus.declined.id)
        end
      end
    end

    context "bulk approve with emails" do
      it "should send confirmation emails for each bulk approved booking" do
        @user = create(:user, :admin)
        session[:user_id] = @user.id
        booker = create(:user, :regular_user)
        booking1 = create(:sub_space_booking, sub_space: @subspace, user: booker)
        booking2 = create(:sub_space_booking, sub_space: @subspace, user: booker)
        
        ActionMailer::Base.deliveries.clear
        perform_enqueued_jobs do
          put :bulk_approve_decline, params: {
            bulk_status: 'approve',
            sub_space_booking_ids: [booking1.id, booking2.id]
          }
        end

        expect(ActionMailer::Base.deliveries.size).to eq(2)
        expect(ActionMailer::Base.deliveries.map(&:subject))
          .to eq(["Booking approved", "Booking approved"])
        expect(ActionMailer::Base.deliveries.map(&:to))
          .to match_array([[booking1.user.email], [booking2.user.email]])
      end
    end
  end

  describe "POST/create" do
    context "create booking" do
      it "should return 204 and create a booking" do
        post :create,
             params: {
               sub_space_booking: {
                 sub_space_id: @subspace.id,
                 start_time: DateTime.now,
                 end_time: DateTime.now + 1.hour,
                 name: Faker::Lorem.word,
                 description: Faker::Lorem.sentence
               }
             }
        expect(flash[:notice]).to eq(
          "Booking for #{@subspace.name} created successfully."
        )
        get :bookings, params: { room: @subspace.id }
        expect(JSON.parse(response.body).length).to eq(1)
      end

      it "should return 422 and notify the user they need to enter a name" do
        post :create, format: :json,
             params: {
               sub_space_booking: {
                 sub_space_id: @subspace.id,
                 start_time: DateTime.now,
                 end_time: DateTime.now + 1.hour,
                 description: Faker::Lorem.sentence
               }
             }
        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)["errors"].length).to eq(1)
      end

      it "should return 422 and notify the user they need to enter a description" do
        post :create, format: :json,
             params: {
               sub_space_booking: {
                 sub_space_id: @subspace.id,
                 start_time: DateTime.now,
                 end_time: DateTime.now + 1.hour,
                 name: Faker::Lorem.word
               }
             }
        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)["errors"].length).to eq(1)
      end

      it "should return 422 and notify the user they need to enter a start time" do
        post :create, format: :json,
             params: {
               sub_space_booking: {
                 sub_space_id: @subspace.id,
                 end_time: DateTime.now + 1.hour,
                 name: Faker::Lorem.word,
                 description: Faker::Lorem.sentence
               }
             }
        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)["errors"].length).to eq(1)
      end

      it "should return 422 and notify the user they need to enter a end time" do
        post :create, format: :json,
             params: {
               sub_space_booking: {
                 sub_space_id: @subspace.id,
                 start_time: DateTime.now,
                 name: Faker::Lorem.word,
                 description: Faker::Lorem.sentence
               }
             }
        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)["errors"].length).to eq(1)
      end

      it "should return 422 and notify the user they have exceeded the booking limit" do
        subspace = create(:sub_space, space: @space)
        subspace.maximum_booking_duration = 4
        subspace.save
        post :create, format: :json,
             params: {
               sub_space_booking: {
                 sub_space_id: subspace.id,
                 start_time: DateTime.now,
                 end_time: DateTime.now + 5.hour,
                 name: Faker::Lorem.word,
                 description: Faker::Lorem.sentence
               }
             }
        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)["errors"].length).to eq(1)
      end

      it "should return 422 and notify the user they have exceeded the weekly booking limit" do
        subspace = create(:sub_space, space: @space)
        subspace.maximum_booking_hours_per_week = 4
        subspace.save
        1..2.times do
          post :create, format: :json,
               params: {
                 sub_space_booking: {
                   sub_space_id: subspace.id,
                   start_time: DateTime.now,
                   end_time: DateTime.now + 3.hour,
                   name: Faker::Lorem.word,
                   description: Faker::Lorem.sentence
                 }
               }
        end
        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)["errors"].length).to eq(1)
      end

      it "should return 302 and allow the admin to exceed the booking limits" do
        @user = create(:user, :admin)
        session[:user_id] = @user.id
        subspace = create(:sub_space, space: @space)
        subspace.maximum_booking_duration = 4
        subspace.maximum_booking_hours_per_week = 5
        subspace.save
        1..2.times do
          post :create,
               params: {
                 sub_space_booking: {
                   sub_space_id: subspace.id,
                   start_time: DateTime.now,
                   end_time: DateTime.now + 10.hour,
                   name: Faker::Lorem.word,
                   description: Faker::Lorem.sentence
                 }
               }
        end
        expect(flash[:notice]).to eq(
          "Booking for #{subspace.name} created successfully."
        )
      end
    end

    describe "DELETE/delete" do
      it "should return 302 and delete the booking" do
        @user = create(:user, :admin)
        @booking_user = create(:user)
        session[:user_id] = @user.id
        @booking =
          create(:sub_space_booking, sub_space: @subspace, user: @booking_user)
        delete :delete, params: { sub_space_booking_id: @booking.id }
        expect(flash[:notice]).to eq(
          "Booking for #{@booking.sub_space.name} deleted successfully."
        )
      end
      it "should return 302 and delete the booking" do
        @booking_user = create(:user)
        session[:user_id] = @booking_user.id
        @booking =
          create(:sub_space_booking, sub_space: @subspace, user: @booking_user)
        delete :delete, params: { sub_space_booking_id: @booking.id }
        expect(flash[:notice]).to eq(
          "Booking for #{@booking.sub_space.name} deleted successfully."
        )
      end
      it "should return 302 and not delete the booking" do
        @user = create(:user)
        @booking_user = create(:user)
        session[:user_id] = @user.id
        @booking =
          create(:sub_space_booking, sub_space: @subspace, user: @booking_user)
        delete :delete, params: { sub_space_booking_id: @booking.id }
        expect(flash[:alert]).to eq(
          "You must be the owner of this booking or an admin to delete it."
        )
      end
    end
  end

  describe "DELETE/delete" do
    context "delete booking" do
      it "should return 302 and delete the booking" do
        @user = create(:user, :admin)
        @booking_user = create(:user)
        session[:user_id] = @user.id
        @booking =
          create(:sub_space_booking, sub_space: @subspace, user: @booking_user)
        delete :delete, params: { sub_space_booking_id: @booking.id }
        expect(flash[:notice]).to eq(
          "Booking for #{@booking.sub_space.name} deleted successfully."
        )
      end
      it "should return 302 and delete the booking" do
        @booking_user = create(:user)
        session[:user_id] = @booking_user.id
        @booking =
          create(:sub_space_booking, sub_space: @subspace, user: @booking_user)
        delete :delete, params: { sub_space_booking_id: @booking.id }
        expect(flash[:notice]).to eq(
          "Booking for #{@booking.sub_space.name} deleted successfully."
        )
      end
      it "should return 302 and not delete the booking" do
        @user = create(:user)
        @booking_user = create(:user)
        session[:user_id] = @user.id
        @booking =
          create(:sub_space_booking, sub_space: @subspace, user: @booking_user)
        delete :delete, params: { sub_space_booking_id: @booking.id }
        expect(flash[:alert]).to eq(
          "You must be the owner of this booking or an admin to delete it."
        )
      end
    end
  end
end
