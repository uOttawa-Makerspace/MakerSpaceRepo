require "rails_helper"

# Chunk 15: Admin::KeysController and Admin::KeyTransactionsController.
# AdminAreaController gate: a guest goes to the login page, anyone else
# who is not an admin is redirected to "/" with no flash. Pins the whole chain:
# key request (waiting) -> admin approve/deny -> key created -> assigned
# (KeyTransaction with deposit) -> revoked (return date + deposit return).
RSpec.describe "Admin keys",
  type: :request,
  mutant_expression: [
    "Admin::KeysController*",
    "Admin::KeyTransactionsController*",
  ] do
  let!(:space) { create(:space) }
  let!(:holder) { create(:user, :staff) }
  let!(:supervisor) { create(:user, :admin) }
  let!(:key) { create(:key, :regular_key_type, :inventory_status, space: space, number: 11) }

  let(:hand_out_refusal) { "Use Assign and Revoke to give a key to a holder or take it back." }

  def key_attrs(extra = {})
    { number: 21, space_id: space.id, key_type: "regular", status: "inventory" }.merge(extra)
  end

  # The problems listed on a form the server sent back.
  def refusals
    Nokogiri::HTML(response.body).css("#error_explanation li").map(&:text)
  end

  describe "auth matrix" do
    calls = {
      index: -> { get admin_keys_path },
      show: -> { get admin_key_path(key) },
      new: -> { get new_admin_key_path },
      edit: -> { get edit_admin_key_path(key) },
      assign: -> { get admin_key_assign_path(key) },
      revoke: -> { get admin_key_revoke_path(key) },
      history: -> { get admin_key_history_path(key) },
      requests: -> { get requests_admin_keys_path },
      create: -> { post admin_keys_path, params: { key: key_attrs } },
      update: -> { patch admin_key_path(key), params: { key: { additional_info: "x" } } },
      destroy: -> { delete admin_key_path(key) },
      assign_key: -> { patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id }, deposit_amount: 20 } },
      revoke_key: -> { patch admin_key_revoke_key_path(key) },
      approve: -> { patch approve_key_request_admin_keys_path, params: { id: 1 } },
      deny: -> { patch deny_key_request_admin_keys_path, params: { id: 1 } },
      transactions: -> { get admin_key_transactions_path },
      transaction_update: -> { patch admin_key_transaction_path(1), params: { key_transaction: { deposit_return_date: "2024-01-01" } } }
    }
    calls.each do |name, call|
      %i[guest regular staff volunteer].each do |role|
        it "#{name}: #{role} is bounced" do
          sign_in_as(role)
          instance_exec(&call)
          expect_admin_area_bounce(guest: role == :guest)
        end
      end
    end

    it "changes nothing when a staff member tries the write actions" do
      sign_in_as(:staff)
      expect { post admin_keys_path, params: { key: key_attrs } }.not_to change(Key, :count)
      expect { delete admin_key_path(key) }.not_to change(Key, :count)
      expect { patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id }, deposit_amount: 20 } }.not_to change(KeyTransaction, :count)
      expect(key.reload.status).to eq("inventory")
    end
  end

  describe "as admin: CRUD" do
    before { sign_in_as(:admin) }

    it "renders index, new, edit, show, history, requests" do
      get admin_keys_path
      expect(response).to have_http_status(:ok)
      get new_admin_key_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("#{space.name} (#{space.keycode})")
      get edit_admin_key_path(key)
      expect(response).to have_http_status(:ok)
      get admin_key_path(key)
      expect(response).to have_http_status(:ok)
      get admin_key_history_path(key)
      expect(response).to have_http_status(:ok)
      get requests_admin_keys_path
      expect(response).to have_http_status(:ok)
    end

    it "redirects every member action with an unknown id to the index with an alert" do
      [-> { get admin_key_path(0) }, -> { get edit_admin_key_path(0) }, -> { get admin_key_assign_path(0) },
       -> { get admin_key_revoke_path(0) }, -> { get admin_key_history_path(0) }, -> { delete admin_key_path(0) }].each do |call|
        instance_exec(&call)
        expect(response).to redirect_to(admin_keys_path)
        expect(flash[:alert]).to eq("The key id was not found.")
      end
    end

    it "refuses a status or key type outside the list with a message and creates nothing" do
      [{ status: "bogus" }, { key_type: "bogus" }].each do |bad|
        expect { post admin_keys_path, params: { key: key_attrs(bad) } }.not_to change(Key, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(refusals).to include(a_string_including("Selection is not valid."))
      end
    end

    it "creates a key" do
      expect { post admin_keys_path, params: { key: key_attrs } }.to change(Key, :count).by(1)
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:notice]).to eq("Successfully created key.")
      expect(Key.last).to have_attributes(number: "21", space_id: space.id, status: "inventory", key_type: "regular")
    end

    it "shows the form again for an invalid key (duplicate number in a space)" do
      expect { post admin_keys_path, params: { key: key_attrs(number: 11) } }.not_to change(Key, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(refusals).to eq(["A key already has that number"])
    end

    it "requires a custom keycode for non-regular keys" do
      expect { post admin_keys_path, params: { key: { number: 5, key_type: "keycard", status: "inventory" } } }.not_to change(Key, :count)
      post admin_keys_path, params: { key: { number: 5, key_type: "keycard", status: "inventory", custom_keycode: "ABC" } }
      expect(Key.last).to have_attributes(key_type: "keycard", custom_keycode: "ABC", space_id: nil)
    end

    it "updates a key" do
      patch admin_key_path(key), params: { key: { additional_info: "Cage 3" } }
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:notice]).to eq("The key was successfully updated.")
      expect(key.reload.additional_info).to eq("Cage 3")
    end

    it "refuses to make an inventory key held by editing it" do
      patch admin_key_path(key), params: { key: { status: "held" } }
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:alert]).to eq(hand_out_refusal)
      expect(key.reload.status).to eq("inventory")
      expect(KeyTransaction.count).to eq(0)
    end

    it "shows the edit form again on an invalid update" do
      patch admin_key_path(key), params: { key: { number: "" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(refusals).to eq(["A key number is required"])
      expect(key.reload.number).not_to eq("")
    end

    it "ignores a status change on a held key" do
      key.update!(status: :held, user: holder, supervisor: supervisor)
      patch admin_key_path(key), params: { key: { status: "lost", additional_info: "n" } }
      expect(key.reload).to have_attributes(status: "held", additional_info: "n")
    end

    # create/update never set a holder or the held status; Assign does, with the transaction.
    describe "setting a holder or the held status directly" do
      let(:holder_attrs) { { user_id: holder.id, supervisor_id: supervisor.id, status: "held" } }

      before do
        create(:key_request, :status_approved, :all_questions_answered, user: holder, supervisor: supervisor, space: space)
      end

      it "update is refused even for a holder with an approved request" do
        patch admin_key_path(key), params: { key: holder_attrs }
        expect(flash[:alert]).to eq(hand_out_refusal)
        expect(key.reload).to have_attributes(user_id: nil, status: "inventory")
        expect(KeyTransaction.count).to eq(0)
      end

      it "update is refused when only a holder is posted" do
        patch admin_key_path(key), params: { key: { user_id: holder.id } }
        expect(flash[:alert]).to eq(hand_out_refusal)
        expect(key.reload.user_id).to be_nil
      end

      it "create is refused" do
        expect {
          post admin_keys_path, params: { key: key_attrs.merge(number: 77, **holder_attrs) }
        }.not_to change(Key, :count)
        expect(flash[:alert]).to eq(hand_out_refusal)
      end

      it "create ignores a blank holder" do
        expect {
          post admin_keys_path, params: { key: key_attrs.merge(number: 77, user_id: "") }
        }.to change(Key, :count).by(1)
      end

      it "update refuses to blank the holder of a held key (revoke_key is the path)" do
        key.update_columns(status: Key.statuses[:held], user_id: holder.id, supervisor_id: supervisor.id)
        patch admin_key_path(key), params: { key: { user_id: "", additional_info: "n" } }
        expect(flash[:alert]).to eq(hand_out_refusal)
        expect(key.reload).to have_attributes(status: "held", user_id: holder.id)
        expect(key.additional_info).not_to eq("n")
      end

      it "update cannot move a held key to another holder (revoke then assign)" do
        other = create(:user, :staff)
        create(:key_request, :status_approved, :all_questions_answered, user: other, supervisor: supervisor, space: space)
        key.update_columns(status: Key.statuses[:held], user_id: holder.id, supervisor_id: supervisor.id)
        patch admin_key_path(key), params: { key: { user_id: other.id } }
        expect(flash[:alert]).to eq(hand_out_refusal)
        expect(key.reload.user_id).to eq(holder.id)
      end

      it "leaves a held key's unchanged holder editable" do
        key.update_columns(status: Key.statuses[:held], user_id: holder.id, supervisor_id: supervisor.id)
        patch admin_key_path(key), params: { key: { user_id: holder.id, additional_info: "n" } }
        expect(key.reload.additional_info).to eq("n")
      end

      it "update is refused when the held status is posted as its number" do
        patch admin_key_path(key), params: { key: { status: Key.statuses[:held] } }, as: :json
        expect(flash[:alert]).to eq(hand_out_refusal)
        expect(key.reload.status).to eq("inventory")
        expect(KeyTransaction.count).to eq(0)
      end

      it "create is refused for the held status with no holder" do
        expect {
          post admin_keys_path, params: { key: key_attrs.merge(number: 78, status: "held") }
        }.not_to change(Key, :count)
        expect(flash[:alert]).to eq(hand_out_refusal)
      end

      it "update ignores a held status posted for an already held key" do
        key.update_columns(status: Key.statuses[:held], user_id: holder.id, supervisor_id: supervisor.id)
        patch admin_key_path(key), params: { key: { status: "held", additional_info: "n" } }
        expect(key.reload).to have_attributes(status: "held", user_id: holder.id, additional_info: "n")
        expect(KeyTransaction.count).to eq(0)
      end
    end

    it "refuses to delete a key with transactions, whether it is held or back in inventory" do
      key.assign_to!(holder, { supervisor_id: supervisor.id }, 10)

      expect { delete admin_key_path(key) }.not_to(change { [Key.count, KeyTransaction.count] })
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:alert])
        .to eq("The key was not deleted. This key has transactions and cannot be deleted. Revoke it if someone " \
               "holds it, then mark it as lost, broken or unrecoverable instead.")

      key.revoke!
      expect { delete admin_key_path(key) }.not_to(change { [Key.count, KeyTransaction.count] })
    end

    it "says in French that a key with transactions was not deleted" do
      KeyTransaction.create!(user: holder, key: key, deposit_amount: 10)

      expect { delete admin_key_path(key, locale: "fr") }.not_to change(Key, :count)
      expect(flash[:alert]).to eq("La clé n'a pas été supprimée. " \
                                  "Cette clé a des transactions et ne peut pas être supprimée. Retirez-la si " \
                                  "quelqu'un la détient, puis marquez-la plutôt comme perdue, brisée ou irrécupérable.")
    end

    it "destroys a key that was never handed out" do
      expect { delete admin_key_path(key) }.to change(Key, :count).by(-1)
      expect(flash[:notice]).to eq("Successfully deleted key.")
    end
  end

  describe "assignment, deposit and return chain",
    mutant_expression: [
      "Admin::KeysController#assign",
      "Admin::KeysController#assign_key",
      "Admin::KeysController#revoke_key",
    ] do
    before do
      sign_in_as(:admin)
      # assignment requires the holder's key request to be approved
      unless RSpec.current_example.metadata[:no_request]
        create(:key_request, :status_approved, :all_questions_answered, user: holder, supervisor: supervisor, space: space)
      end
    end

    it "renders the assign page flagging staff without an approved request form", no_request: true do
      create(:key_request, :status_waiting_for_approval, :all_questions_answered, user: holder, supervisor: supervisor, space: space)
      get admin_key_assign_path(key)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Request form awaiting approval")
    end

    it "lists several staff holders with their request status without a query per holder" do
      3.times do
        extra = create(:user, :staff)
        create(:key_request, :status_approved, :all_questions_answered, user: extra, supervisor: supervisor, space: space)
      end

      get admin_key_assign_path(key)

      expect(response).to have_http_status(:ok)
      expect(response.body.scan(/<option /).size).to be >= 4
    end

    it "offers the admins as supervisors and the staff as holders, each by name ignoring case" do
      lower = create(:user, :admin, name: "bravo supervisor")
      upper = create(:user, :admin, name: "Alpha Supervisor")
      supervisor.update!(name: "Zed Supervisor")
      signed_in = User.where(role: "admin").where.not(id: [lower.id, upper.id, supervisor.id]).sole
      signed_in.update!(name: "Yan Admin")
      holder.update!(name: "Zoe Holder")
      lower_holder = create(:user, :staff, name: "abe holder")
      regular = create(:user, :regular_user, name: "Aaron Regular")

      get admin_key_assign_path(key)

      page = Nokogiri::HTML(response.body)
      supervisors = page.css("#supervisor-select option").map { |option| [option.text, option["value"]] }
      expect(supervisors.drop(1)).to eq([["Alpha Supervisor", upper.id.to_s], ["bravo supervisor", lower.id.to_s],
                                         ["Yan Admin", signed_in.id.to_s], ["Zed Supervisor", supervisor.id.to_s]])
      expect(supervisors.first.last).to eq("")
      holders = page.css("#key-request-select option").map { |option| option["value"] }
      expect(holders.index(lower_holder.id.to_s)).to be < holders.index(holder.id.to_s)
      expect(holders).not_to include(regular.id.to_s)
    end

    it "assigns an inventory key: key becomes held and a KeyTransaction with the deposit is created" do
      expect {
        patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 25 }
      }.to change(KeyTransaction, :count).by(1)
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:notice]).to eq("Successfully assigned key")
      expect(key.reload).to have_attributes(status: "held", user_id: holder.id, supervisor_id: supervisor.id)
      tx = key.get_latest_key_transaction
      expect(tx).to have_attributes(user_id: holder.id, deposit_amount: 25, return_date: nil, deposit_return_date: nil)
    end

    it "refuses to assign a key that is not in inventory" do
      key.update!(status: :lost)
      expect { patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id }, deposit_amount: 25 } }.not_to change(KeyTransaction, :count)
      expect(flash[:alert]).to start_with("The key was not assigned. ")
    end

    it "refuses to assign without a supervisor (held keys require one) and leaves the key unchanged" do
      expect { patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id }, deposit_amount: 25 } }.not_to change(KeyTransaction, :count)
      expect(flash[:alert]).to start_with("The key was not assigned. ")
      expect(key.reload.status).to eq("inventory")
    end

    it "refuses to assign without a deposit amount, leaving the key and transactions unchanged" do
      expect { patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id } } }.not_to change(KeyTransaction, :count)
      expect(flash[:alert]).to start_with("The key was not assigned. Deposit amount")
      expect(key.reload).to have_attributes(status: "inventory", user_id: nil, supervisor_id: nil)
    end

    it "refuses a deposit above 999.99 or below zero with a message, saving nothing" do
      params = { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: "1000.00" }
      expect { patch admin_key_assign_key_path(key), params: params }.not_to change(KeyTransaction, :count)
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:alert]).to eq("The key was not assigned. Deposit amount can be at most $999.99")
      expect(key.reload).to have_attributes(status: "inventory", user_id: nil, supervisor_id: nil)

      patch admin_key_assign_key_path(key), params: params.merge(deposit_amount: "1000.00", locale: "fr")
      expect(flash[:alert]).to eq("La clé n'a pas été attribuée. Montant du dépôt ne peut pas dépasser 999,99 $")

      expect { patch admin_key_assign_key_path(key), params: params.merge(deposit_amount: "-0.01", locale: "en") }
        .not_to change(KeyTransaction, :count)
      expect(flash[:alert]).to eq("The key was not assigned. Deposit amount cannot be negative")
    end

    it "records a deposit of exactly 999.99" do
      expect {
        patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: "999.99" }
      }.to change(KeyTransaction, :count).by(1)
      expect(key.get_latest_key_transaction.deposit_amount).to eq(BigDecimal("999.99"))
    end

    it "refuses with a message when a key in inventory still has an open transaction" do
      KeyTransaction.create!(key: key, user: holder, deposit_amount: 5)
      expect {
        patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 25 }
      }.not_to change(KeyTransaction, :count)
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:alert]).to start_with("The key was not assigned. ") & include("already has an open transaction")
      expect(key.reload).to have_attributes(status: "inventory", user_id: nil)
    end

    # Midday Eastern, so the server's UTC date and Date.current agree.
    it "revokes a held key: back to inventory, return date set and zero deposit marked returned" do
      travel_to(Time.zone.now.change(hour: 12))
      patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 0 }
      patch admin_key_revoke_key_path(key)
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:notice]).to eq("Successfully revoked key")
      expect(key.reload).to have_attributes(status: "inventory", user_id: nil)
      expect(key.get_latest_key_transaction).to have_attributes(return_date: Date.current, deposit_return_date: Date.current)
    end

    it "stamps the app-zone date as the return date when revoked in the Eastern evening" do
      travel_to(Time.find_zone!("America/Toronto").local(2026, 3, 10, 22, 30))
      patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 0 }
      patch admin_key_revoke_key_path(key)
      expect(key.get_latest_key_transaction.return_date).to eq(Date.new(2026, 3, 10))
    end

    it "revokes with a non-zero deposit: deposit stays outstanding unless a return date is given" do
      travel_to(Time.zone.now.change(hour: 12))
      patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 30 }
      patch admin_key_revoke_key_path(key)
      tx = key.get_latest_key_transaction
      expect(tx).to have_attributes(return_date: Date.current, deposit_return_date: nil)
      expect(KeyTransaction.awaiting_deposit_return).to include(tx)
    end

    it "revokes with an explicit deposit_return_date" do
      patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 30 }
      patch admin_key_revoke_key_path(key), params: { deposit_return_date: "2024-03-05" }
      expect(key.get_latest_key_transaction.deposit_return_date).to eq(Date.new(2024, 3, 5))
    end

    it "refuses to revoke a key that is not held" do
      patch admin_key_revoke_key_path(key)
      expect(flash[:alert]).to eq("The key was not revoked. Only a held key can be revoked.")
    end

    it "refuses to revoke a held key with no open transaction, changing nothing" do
      key.update!(status: :held, user: holder, supervisor: supervisor)
      expect { patch admin_key_revoke_key_path(key) }.not_to change(KeyTransaction, :count)
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:alert]).to eq("The key was not revoked. This key has no open transaction to close.")
      expect(key.reload).to have_attributes(status: "held", user_id: holder.id)
    end

    it "revoke closes the transaction and returns the key in one step" do
      patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 30 }
      patch admin_key_revoke_key_path(key)
      expect(key.reload).to have_attributes(status: "inventory", user_id: nil)
      expect(KeyTransaction.where(key: key).not_returned).to be_empty
    end

    it "refuses to assign to an unknown user with an alert, changing nothing" do
      expect { patch admin_key_assign_key_path(key), params: { key: { user_id: 0 }, deposit_amount: 1 } }.not_to change(KeyTransaction, :count)
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:alert]).to eq("The key was not assigned. The selected key holder was not found.")
      expect(key.reload).to have_attributes(status: "inventory", user_id: nil)
    end

    it "refuses an unreadable deposit return date, leaving the key held and its transaction open" do
      patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 30 }
      patch admin_key_revoke_key_path(key), params: { deposit_return_date: "not a date" }
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:alert]).to eq("The key was not revoked. Enter the deposit return date as a valid date.")
      expect(key.reload).to have_attributes(status: "held", user_id: holder.id)
      expect(KeyTransaction.where(key: key).not_returned.count).to eq(1)
    end
  end

  describe "key request approval",
    mutant_expression: [
      "Admin::KeysController#requests",
      "Admin::KeysController#approve_key_request",
      "Admin::KeysController#deny_key_request",
      "Admin::KeysController#answer_key_request",
    ] do
    let!(:kr) { create(:key_request, :status_waiting_for_approval, :all_questions_answered, user: holder, supervisor: supervisor, space: space) }
    before { sign_in_as(:admin) }

    it "approves a waiting request" do
      patch approve_key_request_admin_keys_path, params: { id: kr.id }
      expect(response).to redirect_to(requests_admin_keys_path)
      expect(flash[:notice]).to eq("Successfully approved key request.")
      expect(kr.reload.status).to eq("approved")
    end

    it "denies a waiting request and stores the reason" do
      patch deny_key_request_admin_keys_path, params: { id: kr.id, denial_reason: "Supervisor must be a professor" }
      expect(flash[:notice]).to eq("Successfully denied key request.")
      expect(kr.reload).to have_attributes(status: "denied", denial_reason: "Supervisor must be a professor")
    end

    it "denies a waiting request without a reason" do
      patch deny_key_request_admin_keys_path, params: { id: kr.id, denial_reason: "" }
      expect(kr.reload).to have_attributes(status: "denied", denial_reason: nil)
    end

    it "mails the requester in French and English after a denial, with the reason" do
      perform_enqueued_jobs do
        patch deny_key_request_admin_keys_path, params: { id: kr.id, denial_reason: "Supervisor must be a professor" }
      end
      mail = ActionMailer::Base.deliveries.sole
      expect(mail.to).to eq([holder.email])
      expect(mail.subject).to eq("MakerRepo - Demande de clé refusée // Key request denied")
      expect(mail.body.decoded).to include("Supervisor must be a professor")
    end

    it "mails the requester without a reason line when none was given" do
      perform_enqueued_jobs { patch deny_key_request_admin_keys_path, params: { id: kr.id } }
      mail = ActionMailer::Base.deliveries.sole
      expect(mail.body.decoded).not_to include("Reason given:")
    end

    it "mails once when the same request is denied twice" do
      perform_enqueued_jobs do
        patch deny_key_request_admin_keys_path, params: { id: kr.id, denial_reason: "First" }
        patch deny_key_request_admin_keys_path, params: { id: kr.id, denial_reason: "Second" }
      end
      expect(ActionMailer::Base.deliveries.size).to eq(1)
      expect(kr.reload.denial_reason).to eq("First")
    end

    it "mails the reason written at denial even if the owner resubmits before delivery" do
      patch deny_key_request_admin_keys_path, params: { id: kr.id, denial_reason: "Supervisor must be a professor" }
      kr.reload.submit
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries.sole.body.decoded).to include("Supervisor must be a professor")
    end

    it "asks for confirmation on the deny button of the requests page and the request page" do
      get requests_admin_keys_path
      form = Nokogiri::HTML(response.body).at_css("form[action='#{deny_key_request_admin_keys_path(id: kr.id)}']")
      expect(form.at_css("button[disabled]")["data-confirmation-message-value"]).to eq(I18n.t("confirmations.key_requests.deny"))
      expect(form.at_css("label[for='denial_reason_#{kr.id}']")).to be_present
      get key_request_path(kr.id)
      page_form = Nokogiri::HTML(response.body).at_css("form[action='#{deny_key_request_admin_keys_path(id: kr.id)}']")
      expect(page_form.at_css("button[disabled]")["data-confirmation-message-value"]).to be_present
      expect(page_form.at_css("input#denial_reason_#{kr.id}")).to be_present
    end

    it "sends no mail when the request is not denied" do
      kr.update_columns(status: KeyRequest.statuses[:approved])
      perform_enqueued_jobs { patch deny_key_request_admin_keys_path, params: { id: kr.id, denial_reason: "No" } }
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(kr.reload).to have_attributes(status: "approved", denial_reason: nil)
    end

    it "sends no mail and keeps the request waiting when the reason is too long" do
      perform_enqueued_jobs do
        patch deny_key_request_admin_keys_path, params: { id: kr.id, denial_reason: "x" * 1001 }
      end
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(flash[:alert]).to start_with("The key request was not denied.")
      expect(kr.reload.status).to eq("waiting_for_approval")
    end

    it "lists a denied request under Denied, not under Waiting or Approved" do
      kr.deny("No")
      get requests_admin_keys_path
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("table.key-requests-table-denied tbody tr").size).to eq(1)
      expect(doc.css("table.key-requests-table-approval tbody tr, table.key-requests-table-approved tbody tr")).to be_empty
    end

    # Bullet's own bookkeeping reads each attachment's blob, which the page does not, so the query count runs without it.
    it "shows each requester's certificate counts in a number of queries that does not grow with the requests", :aggregate_failures, skip_bullet: true do
      pdf = Rack::Test::UploadedFile.new(StringIO.new("%PDF-1.4"), "application/pdf", original_filename: "cert.pdf")
      add_requests = lambda do
        user = create(:user, :staff)
        create(:key_request, :status_waiting_for_approval, :all_questions_answered, user: user, supervisor: supervisor, space: space)
        certification = KeyCertification.create!(user: user)
        [1, 2, KeyCertification::TOTAL_NUMBER_OF_FILES].each { |n| certification.pdf_file_at(n).attach(pdf.tap(&:rewind)) }
        create(:key_request, :status_approved, :all_questions_answered, user: create(:user, :staff), supervisor: supervisor, space: space)
      end
      add_requests.call
      get requests_admin_keys_path # warm caches
      few = count_queries { get requests_admin_keys_path }
      2.times { add_requests.call }
      get requests_admin_keys_path # warm caches again
      many = count_queries { get requests_admin_keys_path }
      expect(many).to eq(few)

      counts = Nokogiri::HTML(response.body).css("table tbody tr").map { |tr| tr.css("td")[7].text.squish }
      with_files = "#{I18n.t('admin_pages.keys.staff_files_count', attached: 2, total: 9)} #{I18n.t('admin_pages.keys.supervisor_files_count', attached: 1, total: 1)}"
      expect(counts.count(with_files)).to eq(3)
    end

    it "shows the reason field next to Deny for a waiting request" do
      get requests_admin_keys_path
      expect(response.body).to include('name="denial_reason"')
    end

    it "does not approve or deny a request that is not waiting" do
      kr.update_columns(status: KeyRequest.statuses[:approved])
      patch approve_key_request_admin_keys_path, params: { id: kr.id }
      expect(flash[:alert]).to eq("This key request is no longer waiting for approval, so it was left as it is.")
      patch deny_key_request_admin_keys_path, params: { id: kr.id }
      expect(flash[:alert]).to eq("This key request is no longer waiting for approval, so it was left as it is.")
      expect(kr.reload.status).to eq("approved")
    end

    # Another answer reaches the database after this request loaded the key request and before it writes.
    def answered_meanwhile(status, **columns)
      allow(KeyRequest).to receive(:find_by).and_wrap_original do |original, *args, **kwargs|
        original.call(*args, **kwargs).tap do |found|
          KeyRequest.where(id: found.id).update_all(status: KeyRequest.statuses.fetch(status), **columns)
        end
      end
    end

    it "does not overwrite a denial that arrived first, and says the request is no longer waiting" do
      answered_meanwhile("denied", denial_reason: "No supervisor")
      patch approve_key_request_admin_keys_path, params: { id: kr.id }
      expect(flash[:alert]).to eq("This key request is no longer waiting for approval, so it was left as it is.")
      expect(flash[:notice]).to be_nil
      expect(kr.reload).to have_attributes(status: "denied", denial_reason: "No supervisor")
    end

    it "says the request is no longer waiting, and mails nobody, when another denial arrived first" do
      answered_meanwhile("denied", denial_reason: "First")
      perform_enqueued_jobs { patch deny_key_request_admin_keys_path, params: { id: kr.id, denial_reason: "Second" } }
      expect(flash[:alert]).to eq("This key request is no longer waiting for approval, so it was left as it is.")
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(kr.reload.denial_reason).to eq("First")
    end

    it "redirects an unknown request to the key index with an alert" do
      patch approve_key_request_admin_keys_path, params: { id: 0 }
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:alert]).to eq("The key request id was not found.")
    end

    # assign_key requires the holder's key request to be approved
    it "refuses to assign a key to a holder whose request is not approved" do
      kr.update_columns(status: KeyRequest.statuses[:in_progress])
      patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 0 }
      expect(response).to redirect_to(admin_keys_path)
      expect(flash[:alert]).to eq("The key holder must have an approved key request.")
      expect(key.reload.status).to eq("inventory")
    end

    it "refuses to assign a key to a holder with no key request at all" do
      kr.destroy
      patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 0 }
      expect(key.reload.status).to eq("inventory")
    end

    it "assigns the key once the holder's request is approved" do
      kr.update_columns(status: KeyRequest.statuses[:approved])
      patch admin_key_assign_key_path(key), params: { key: { user_id: holder.id, supervisor_id: supervisor.id }, deposit_amount: 0 }
      expect(key.reload.status).to eq("held")
    end
  end

  describe "assigning a key to a Teams program member",
    mutant_expression: [
      "Admin::KeysController#assign",
      "Admin::KeysController#assign_key",
    ] do
    let!(:teams_member) { create(:user, name: "Tess Teamster") }
    let(:assign_params) { { key: { user_id: teams_member.id, supervisor_id: supervisor.id }, deposit_amount: 0 } }

    before do
      teams_member.programs.create!(program_type: Program::TEAMS)
      sign_in_as(:admin)
    end

    it "lists a Teams member with an approved request in the holder picker without a label" do
      create(:key_request, :status_approved, :all_questions_answered, user: teams_member, supervisor: supervisor, space: space)
      get admin_key_assign_path(key)
      expect(response.body).to match(%r{<option value="#{teams_member.id}">Tess Teamster\s*</option>})
    end

    it "flags a Teams member whose request is awaiting approval, and refuses to assign to them" do
      create(:key_request, :status_waiting_for_approval, :all_questions_answered, user: teams_member, supervisor: supervisor, space: space)
      get admin_key_assign_path(key)
      expect(response.body).to match(/Tess Teamster\s+\(Request form awaiting approval\)/)
      expect { patch admin_key_assign_key_path(key), params: assign_params }.not_to change(KeyTransaction, :count)
      expect(flash[:alert]).to eq("The key holder must have an approved key request.")
      expect(key.reload.status).to eq("inventory")
    end

    it "does not list a regular member who has no key request" do
      get admin_key_assign_path(key)
      expect(response.body).not_to include("Tess Teamster")
    end

    it "assigns a key to a Teams member with an approved request" do
      create(:key_request, :status_approved, :all_questions_answered, user: teams_member, supervisor: supervisor, space: space)
      expect { patch admin_key_assign_key_path(key), params: assign_params }.to change(KeyTransaction, :count).by(1)
      expect(key.reload).to have_attributes(status: "held", user_id: teams_member.id)
    end
  end

  describe "key transactions" do
    let!(:tx) { KeyTransaction.create!(user: holder, key: key, deposit_amount: 20, return_date: Date.current) }
    before { sign_in_as(:admin) }

    it "renders index, show and edit" do
      get admin_key_transactions_path
      expect(response).to have_http_status(:ok)
      get admin_key_transaction_path(tx)
      expect(response).to have_http_status(:ok)
      get edit_admin_key_transaction_path(tx)
      expect(response).to have_http_status(:ok)
    end

    it "lists every transaction with its key, holder and supervisor in a number of queries that does not grow with them", :aggregate_failures do
      add_transactions = lambda do
        held = create(:key, :regular_key_type, :inventory_status, space: create(:space), supervisor: create(:user, :admin))
        KeyTransaction.create!(user: create(:user, :staff), key: held, deposit_amount: 20)
        card = create(:key, :keycard_key_type, :inventory_status, supervisor: create(:user, :admin))
        KeyTransaction.create!(user: create(:user, :staff), key: card, deposit_amount: 10)
      end
      add_transactions.call
      get admin_key_transactions_path # warm caches
      few = count_queries { get admin_key_transactions_path }
      2.times { add_transactions.call }
      get admin_key_transactions_path # warm caches again
      many = count_queries { get admin_key_transactions_path }
      expect(many).to eq(few)

      rows = Nokogiri::HTML(response.body).css("table.key-request-all tbody tr").map { |tr| tr.css("td").first(3).map { |td| td.text.squish } }
      expect(rows).to eq(KeyTransaction.order(created_at: :desc).map { |kt| [kt.key.get_keycode, kt.user.name, kt.key.supervisor&.name.to_s] })
    end

    it "redirects an unknown transaction to the index with an alert" do
      get admin_key_transaction_path(0)
      expect(response).to redirect_to(admin_key_transactions_path)
      expect(flash[:alert]).to eq("Key Transaction was not found")
    end

    it "records the deposit return date" do
      patch admin_key_transaction_path(tx), params: { key_transaction: { deposit_return_date: "2024-02-02" } }
      expect(response).to redirect_to(admin_key_transactions_path)
      expect(flash[:notice]).to eq("Successfully updated deposit information")
      expect(tx.reload.deposit_return_date).to eq(Date.new(2024, 2, 2))
      expect(KeyTransaction.awaiting_deposit_return).to be_empty
    end

    it "refuses a blank deposit return date" do
      patch admin_key_transaction_path(tx), params: { key_transaction: { deposit_return_date: "" } }
      expect(flash[:alert]).to eq("Enter the date the deposit was returned.")
      expect(tx.reload.deposit_return_date).to be_nil
    end

    it "treats a missing deposit return date like a blank one" do
      patch admin_key_transaction_path(tx), params: { key_transaction: { deposit_amount: 999 } }
      expect(response).to redirect_to(admin_key_transactions_path)
      expect(flash[:alert]).to eq("Enter the date the deposit was returned.")
      expect(tx.reload.deposit_return_date).to be_nil
      expect(tx.deposit_amount).to eq(20)
    end

    it "only permits deposit_return_date" do
      patch admin_key_transaction_path(tx), params: { key_transaction: { deposit_return_date: "2024-02-02", deposit_amount: 999 } }
      expect(tx.reload.deposit_amount).to eq(20)
    end
  end
end
