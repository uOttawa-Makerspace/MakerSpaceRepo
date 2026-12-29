# frozen_string_literal: true

require "rails_helper"

# A member's flags written while another write of them is under way, on real second connections
# (spec/support/held_write.rb): neither write is lost.
RSpec.describe "Flags of one member written at the same moment",
               type: :request,
               mutant_expression: ["UsersController#flag", "UsersController#remove_flag", "Flaggable*",
                                   "Certification#update_standing!"] do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(Certification, TrainingSession, Training, Skill, Space, Program, User) }
  let!(:admin) { create(:user, :admin) }
  let!(:member) { create(:user, :regular_user) }

  before do
    block_external_http!
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
  end

  after do
    delete_join_rows_since_mark(:spaces_trainings, :space_id, Space)
    delete_created_since_mark(Certification, TrainingSession, Training, Skill, Space, Program, User)
  end

  def another_writes(columns)
    -> { User.where(id: member.id).update_all(columns) }
  end

  it "keeps the flag another staff member adds at the same moment" do
    while_another_writes(another_writes(flagged: true, flag_message: "; other")) do
      post flag_users_path, params: { flagged_user: member.id, flag_message: "late" }
    end

    expect(member.reload).to have_attributes(flagged: true, flag_message: "; other; late")
  end

  it "keeps the flag another staff member adds while one is removed" do
    member.update_columns(flagged: true, flag_message: "; late")

    while_another_writes(another_writes(flag_message: "; late; other")) do
      put remove_flag_users_path, params: { repo_user_id: member.id, flag_msg: "late" }
    end

    expect(member.reload).to have_attributes(flagged: true, flag_message: "; other")
  end

  it "records no second history row for a flag another staff member adds at the same moment" do
    while_another_writes(another_writes(flagged: true, flag_message: "; late")) do
      post flag_users_path, params: { flagged_user: member.id, flag_message: "late" }
    end

    expect(AdminChange.where(subject_id: member.id)).to be_empty
  end

  it "does not wait for a row that only refers to the member" do
    while_another_refers_to(member) do
      post flag_users_path, params: { flagged_user: member.id, flag_message: "late" }
    end

    expect(member.reload.flag_message).to eq("; late")
  end

  it "demotes without waiting for a row that only refers to the member" do
    certification = create(:certification, user: member)

    while_another_refers_to(member) do
      Certification.find(certification.id).update_standing!({ active: false, demotion_reason: "Unsafe" }, by: admin)
    end

    expect(member.reload.flagged).to be(true)
  end

  it "keeps the flag added while the member is being demoted" do
    certification = create(:certification, user: member)

    while_another_writes(another_writes(flagged: true, flag_message: "; other")) do
      Certification.find(certification.id).update_standing!({ active: false, demotion_reason: "Unsafe" }, by: admin)
    end

    expect(member.reload.flag_message).to start_with("; other; This user was demoted in '")
  end

  describe "a change to one certification sent twice at once" do
    let(:certification) { create(:certification, user: member) }
    let(:sentence) { "; This user was demoted in '#{certification.training.name_en}' because 'Unsafe'" }

    def standing(active:, reason:, of: certification)
      Certification.unscoped.find(of.id).update_standing!({ active: active, demotion_reason: reason }, by: admin)
    end

    def while_another_sends(active:, reason:, &)
      while_another_writes(-> { standing(active: active, reason: reason) }, &)
    end

    def recorded(action)
      AdminChange.where(subject_id: member.id, action: action).count
    end

    it "writes the demotion sentence and its history row once" do
      certification

      while_another_sends(active: false, reason: "Unsafe") { standing(active: false, reason: "Unsafe") }

      expect(member.reload.flag_message).to eq(sentence)
      expect(recorded("certification_demoted")).to eq(1)
    end

    it "keeps one sentence, with the later reason, when two reasons are sent" do
      certification

      while_another_sends(active: false, reason: "Unsafe") { standing(active: false, reason: "Late") }

      expect(member.reload.flag_message).to eq(sentence.sub("Unsafe", "Late"))
      expect(certification.class.unscoped.find(certification.id).demotion_reason).to eq("Late")
      expect(recorded("certification_demoted")).to eq(1)
    end

    it "leaves the sentence of a twin certification when a restore is sent twice" do
      twin = create(:certification, user: member, training_session: certification.training_session)
      [certification, twin].each { |demoted| standing(active: false, reason: "Unsafe", of: demoted) }
      expect(member.reload.flag_message).to eq(sentence * 2)

      while_another_sends(active: true, reason: "") { standing(active: true, reason: "") }

      expect(member.reload).to have_attributes(flagged: true, flag_message: sentence)
      expect(recorded("certification_restored")).to eq(1)
    end
  end
end
