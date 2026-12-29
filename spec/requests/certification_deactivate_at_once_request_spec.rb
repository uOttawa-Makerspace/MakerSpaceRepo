# frozen_string_literal: true

require "rails_helper"

# A trainer takes a certification away while an admin's demotion of it is under way, on real second connections
# (spec/support/held_write.rb): the demotion's reason stays, so that a restore takes back the flag it put on the member.
RSpec.describe "A certification deactivated at the same moment as it is demoted",
               type: :request,
               mutant_expression: ["Certification#deactivate", "Certification#update_standing!",
                                   "Certification#lock_with_member!",
                                   "Staff::TrainingSessionsController#revoke_certification"] do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(Certification, TrainingSession, Training, Skill, Space, Program, User) }
  let!(:admin) { create(:user, :admin) }
  let!(:trainer) { create(:user, :staff) }
  let!(:member) { create(:user, :regular_user) }
  let!(:lesson) { create(:training_session, user: trainer) }
  let!(:certification) do
    create(:certification, user: member, training_session: lesson, training: lesson.training)
  end

  before do
    block_external_http!
    lesson.users << member
    post login_authentication_path, params: { username_email: trainer.username, password: "asa32A353#" }
  end

  after do
    delete_join_rows_since_mark(:training_sessions_users, :training_session_id, TrainingSession)
    delete_join_rows_since_mark(:spaces_trainings, :space_id, Space)
    delete_created_since_mark(Certification, TrainingSession, Training, Skill, Space, Program, User)
  end

  def stored
    Certification.unscoped.find(certification.id)
  end

  def demotion
    lambda do
      Certification.find(certification.id).update_standing!({ active: false, demotion_reason: "Unsafe" }, by: admin)
    end
  end

  def expect_the_demotion_to_stand
    expect(stored).to have_attributes(active: false, demotion_reason: "Unsafe", demotion_staff_id: admin.id)
    stored.update_standing!({ active: true }, by: admin)
    expect(member.reload).to have_attributes(flagged: false, flag_message: "")
  end

  it "keeps the admin's reason when the trainer revokes it, and says it was revoked" do
    while_another_writes(demotion) do
      delete revoke_certification_staff_training_session_path(lesson), params: { cert_id: certification.id }
    end

    expect(flash[:notice]).to eq("Revoked Successfully")
    expect_the_demotion_to_stand
  end

  it "keeps the admin's reason when the trainer drops the trainee from the session, and saves the roster" do
    while_another_writes(demotion) do
      patch staff_training_session_path(lesson),
            params: { changed_params: { course: "" }, dropped_users: [member.username] }
    end

    expect(flash[:notice]).to eq("Training session updated succesfully")
    expect(lesson.reload.users).to be_empty
    expect_the_demotion_to_stand
  end

  it "does not wait for a row that only refers to the member" do
    while_another_refers_to(member) do
      delete revoke_certification_staff_training_session_path(lesson), params: { cert_id: certification.id }
    end

    expect(stored).not_to be_active
  end
end
