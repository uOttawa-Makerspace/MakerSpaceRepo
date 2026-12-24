require "rails_helper"

RSpec.describe Certification, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:user).without_validating_presence }
      it { should belong_to(:training_session).without_validating_presence }
    end

    context "has_one" do
      it { should have_one(:space) }
      it { should have_one(:training) }
    end
  end

  describe "Validations" do
    context "presence" do
      it do
        should validate_presence_of(:user).with_message("A user is required.")
      end
    end
  end

  describe "share token" do
    it "is generated on create, URL-safe and never all digits" do
      token = create(:certification).share_token
      expect(token).to match(/\A[A-Za-z0-9_-]{22}\z/)
      expect(token).to match(/\D/)
    end

    it "keeps a token given at create" do
      expect(create(:certification, share_token: "given-token").share_token).to eq("given-token")
    end

    it "differs between certifications" do
      expect(create_list(:certification, 3).map(&:share_token).uniq.size).to eq(3)
    end

    it "does not change when the certification is saved or updated" do
      cert = create(:certification)
      token = cert.share_token
      cert.update!(level: "Advanced")
      cert.touch
      cert.save!
      expect(cert.reload.share_token).to eq(token)
    end

    it "cannot be assigned on a saved certification" do
      cert = create(:certification)
      expect { cert.share_token = "other" }.to raise_error(ActiveRecord::ReadonlyAttributeError)
      expect(cert.reload.share_token).to match(/\A[A-Za-z0-9_-]{22}\z/)
    end

    it "is required on create" do
      allow(described_class).to receive(:generate_share_token).and_return("")
      expect(build(:certification)).not_to be_valid
    end

    it "is unique in the database" do
      first = create(:certification)
      second = create(:certification)
      expect { described_class.unscoped.where(id: second.id).update_all(share_token: first.share_token) }
        .to raise_error(ActiveRecord::RecordNotUnique)
    end

    describe ".find_for_badge_page!" do
      let!(:cert) { create(:certification) }

      it "finds by token and by numeric id" do
        expect(described_class.find_for_badge_page!(cert.share_token)).to eq(cert)
        expect(described_class.find_for_badge_page!(cert.id.to_s)).to eq(cert)
      end

      it "raises not found for an unknown token or id" do
        expect { described_class.find_for_badge_page!("nope") }.to raise_error(ActiveRecord::RecordNotFound)
        expect { described_class.find_for_badge_page!("0") }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end
  end

  describe "Scopes" do
    context "#default_scope" do
      it "should return only active certifications" do
        3.times { create(:certification) }
        2.times { create(:certification, :inactive) }
        expect(Certification.count).to eq(3)
      end
    end

    context "#inactive" do
      it "should return only inactive certifications (active: false)" do
        3.times { create(:certification) }
        2.times { create(:certification, :inactive) }
        expect(Certification.inactive.count).to eq(2)
      end
    end

    context "#filter_by_attribute" do
      it "should filter by user name, training name or demotions reason" do
        3.times { create(:certification) }
        2.times { create(:certification, :inactive) }
        2.times do
          create(:certification, :inactive, demotion_reason: "This is a reason")
        end
        cert_filtered = Certification.filter_by_attribute("This is a reason")
        expect(cert_filtered.count).to eq(2)
        expect(cert_filtered.pluck(:demotion_reason).uniq).to eq(
          ["This is a reason"]
        )
      end

      it "matches the user name, training names and reason regardless of case, among inactive certifications only" do
        user = create(:user, name: "Pat Searchable")
        training = create(:training, name_en: "Lathe Basics", name_fr: "Tournage Initial")
        session = create(:training_session, training: training)
        hit = create(:certification, :inactive, user: user, training_session: session, training: training,
                                           demotion_reason: "Misuse")
        create(:certification, :inactive, user: create(:user, name: "Other Person"))
        create(:certification, user: user, training_session: session, training: training)

        ["PAT SEARCH", "lathe", "TOURNAGE", "misuse"].each do |term|
          expect(Certification.filter_by_attribute(term).to_a).to eq([hit])
        end
        expect(Certification.filter_by_attribute("zzzz")).to be_empty
        expect(Certification.filter_by_attribute("  ").to_a.size).to eq(2)
      end

      it "ignores accents and matches wildcard characters literally" do
        accented = create(:certification, :inactive, user: create(:user, name: "Zoé Lathe"),
                                                    demotion_reason: "100% rude_ness")
        create(:certification, :inactive, user: create(:user, name: "Plain Name"), demotion_reason: "Other")
        expect(Certification.filter_by_attribute("zoe lathe").to_a).to eq([accented])
        expect(Certification.filter_by_attribute("%").to_a).to eq([accented])
        expect(Certification.filter_by_attribute("_").to_a).to eq([accented])
        expect(Certification.filter_by_attribute("rude_n").to_a).to eq([accented])
        expect(Certification.filter_by_attribute("rudexn")).to be_empty
      end
    end
  end

  describe "Methods" do
    context "#trainer" do
      it "should return the name of the trainer" do
        certification = create(:certification)
        training_session = certification.training_session
        user = training_session.user
        expect(certification.trainer.name).to eq(User.find(user.id).name)
      end
    end

    context "#certify_user" do
      it "should certify user" do
        user = create(:user, :regular_user)
        training_session = create(:training_session, level: "Beginner")
        expect do
          Certification.certify_user(training_session.id, user.id, training_session.level)
        end.to change { Certification.count }.by(1)
        expect(
          Certification.find_by(
            user: user,
            training_session: training_session,
            level: training_session.level
          ).present?
        ).to eq(true)
      end
    end

    context ".certify_user with certifications of other trainings" do
      it "returns the certification held for each session's own training, not a new one" do
        user = create(:user, :regular_user)
        first_session = create(:training_session, level: "Beginner")
        second_session = create(:training_session, level: "Beginner")
        sessions = [first_session, second_session]
        certify_both = -> { sessions.map { |session| Certification.certify_user(session.id, user.id, "Beginner") } }
        held = certify_both.call

        expect(first_session.training_id).not_to eq(second_session.training_id)
        expect(held.uniq.size).to eq(2)
        expect { expect(certify_both.call).to eq(held) }.not_to change(Certification, :count)
      end
    end

    context "#get_badge_path" do
      it "should return bronze path for beginners" do
        training_session = create(:training_session, level: "Beginner")
        certification =
          create(:certification, training_session: training_session)
        expect(certification.get_badge_path).to eq("images/badges/bronze.png")
      end

      it "should return silver path for Intermediate" do
        training_session = create(:training_session, level: "Intermediate")
        certification =
          create(:certification, training_session: training_session)
        expect(certification.get_badge_path).to eq("images/badges/silver.png")
      end

      it "should return gold path for Advanced" do
        training_session = create(:training_session, level: "Advanced")
        certification =
          create(:certification, training_session: training_session)
        expect(certification.get_badge_path).to eq("images/badges/golden.png")
      end

      it "returns the medal of its own level for a certification without a training session" do
        certification = Certification.create!(user: create(:user), level: "Advanced")
        expect(certification.get_badge_path).to eq("images/badges/golden.png")
      end
    end

    context "#earned_level" do
      it "is the session's level, or the certification's own without a session" do
        session = create(:training_session, level: "Intermediate")
        from_session = Certification.create!(user: create(:user), training_session: session, level: "Beginner")
        without_session = Certification.create!(user: create(:user), level: "Advanced")

        expect([from_session, without_session].map(&:earned_level)).to eq(%w[Intermediate Advanced])
      end
    end

    context "#highest_level" do
      it "should certify user" do
        user = create(:user, :regular_user)
        training = create(:training)
        ts1 = create(:training_session, training: training)
        ts1.users << user
        ts2 =
          create(:training_session, training: training, level: "Intermediate")
        ts2.users << user
        create(:certification, training_session: ts1, user: user, level: ts1.level, training: ts1.training)
        create(:certification, training_session: ts2, user: user, level: ts2.level, training: ts2.training)
        expect(user.certifications.highest_level.count).to eq(1)
        expect(
          user.certifications.highest_level.last.training_session.level
        ).to eq("Intermediate")
      end
    end
  end

  describe "Chunk 12: awarding rules and levels" do
    let(:training) { create(:training) }
    let(:ts) { create(:training_session, training: training, level: "Beginner") }
    let(:user) { create(:user, :regular_user) }

    it "requires a level among Beginner/Intermediate/Advanced" do
      cert = Certification.new(user: user, level: "Expert")
      expect(cert).not_to be_valid
      expect(cert.errors[:level]).to eq(["A level is required."])
      expect(Certification.new(user: user, level: "Advanced")).to be_valid
    end

    # certify_user no longer adds a second active certification for the same user + training + level
    it "certify_user creates one active certification per user, training and level, without checking exam results" do
      expect { 2.times { Certification.certify_user(ts.id, user.id, "Beginner") } }.to change(Certification, :count).by(1)
    end

    it "certify_user returns the existing certification for a repeat, even from another session of the same training" do
      first = Certification.certify_user(ts.id, user.id, "Beginner")
      other_session = create(:training_session, user: ts.user, training: training, level: "Beginner")
      expect(Certification.certify_user(other_session.id, user.id, "Beginner")).to eq(first)
    end

    # the repeat check also sees certifications without a training session
    it "certify_user returns the certification a proficient project already granted for that training and level" do
      project = create(:proficient_project, training: training)
      granted = create(:certification, user: user, training_session: nil, training: nil, level: "Beginner")
      create(:proficient_project_session, certification: granted, user: user, proficient_project: project, level: "Beginner")
      expect { expect(Certification.certify_user(ts.id, user.id, "Beginner")).to eq(granted) }
        .not_to change(Certification, :count)
    end

    it "certify_user does not treat a project certification of another training, level or user as a repeat" do
      project = create(:proficient_project, training: create(:training))
      granted = create(:certification, user: user, training_session: nil, training: nil, level: "Beginner")
      create(:proficient_project_session, certification: granted, user: user, proficient_project: project, level: "Beginner")
      other_level = create(:certification, user: user, training_session: nil, training: nil, level: "Advanced")
      create(:proficient_project_session, certification: other_level, user: user, level: "Advanced",
                                          proficient_project: create(:proficient_project, training: training))
      expect { Certification.certify_user(ts.id, user.id, "Beginner") }.to change(Certification, :count).by(1)
      expect { Certification.certify_user(ts.id, create(:user, :regular_user).id, "Advanced") }
        .to change(Certification, :count).by(1)
    end

    it "certify_for_project returns the certification the user already holds for that training and level" do
      held = Certification.certify_user(ts.id, user.id, "Beginner")
      expect { expect(Certification.certify_for_project(user.id, training.id, "Beginner")).to eq(held) }
        .not_to change(Certification, :count)
      expect(held.previously_new_record?).to be(true)
      expect(Certification.certify_for_project(user.id, training.id, "Beginner").previously_new_record?).to be(false)
    end

    it "certify_for_project creates a certification for another level or user, or after the earlier one was deactivated" do
      held = Certification.certify_user(ts.id, user.id, "Beginner")
      expect(Certification.certify_for_project(user.id, training.id, "Advanced")).to be_previously_new_record
      expect(Certification.certify_for_project(create(:user, :regular_user).id, training.id, "Beginner")).to be_previously_new_record
      held.update!(active: false)
      expect(Certification.certify_for_project(user.id, training.id, "Beginner")).to be_previously_new_record
    end

    it "certify_for_project reactivates the most recent revoked project badge only when none is held" do
      project = create(:proficient_project, training: training)
      granted = create(:certification, user: user, training_session: nil, training: nil, level: "Beginner")
      create(:proficient_project_session, certification: granted, user: user, proficient_project: project, level: "Beginner")
      granted.update!(active: false, demotion_reason: Certification::BADGE_REVOKED_REASON)
      restore = Certification.for_projects(user.id, training.id, "Beginner")
      expect(Certification.certify_for_project(user.id, training.id, "Beginner", restore: restore)).to eq(granted)
      expect(granted.reload).to be_active
      expect(Certification.certify_for_project(user.id, training.id, "Beginner", restore: restore).saved_change_to_active?).to be(false)
    end

    it "certify_for_project raises when the certification cannot be saved" do
      expect { Certification.certify_for_project(user.id, training.id, "Expert") }.to raise_error(ActiveRecord::RecordInvalid)
    end

    it "certify_user still certifies a different level, a different user, or after the earlier one was deactivated" do
      first = Certification.certify_user(ts.id, user.id, "Beginner")
      expect { Certification.certify_user(ts.id, user.id, "Advanced") }.to change(Certification, :count).by(1)
      expect { Certification.certify_user(ts.id, create(:user, :regular_user).id, "Beginner") }.to change(Certification, :count).by(1)
      first.update!(active: false)
      expect { Certification.certify_user(ts.id, user.id, "Beginner") }.to change(Certification, :count).by(1)
    end

    it "certify_user raises and saves nothing for an invalid level" do
      expect { Certification.certify_user(ts.id, user.id, "Nope") }
        .to raise_error(ActiveRecord::RecordInvalid).and change(Certification.unscoped, :count).by(0)
    end

    it "resolves training and trainer through the training session" do
      cert = create(:certification, user: user, training_session: ts, training: training)
      expect(cert.training).to eq(training)
      expect(cert.trainer).to eq(ts.user)
      expect(cert.get_name_en).to eq(training.name_en)
      expect(cert.get_skill_id).to eq(training.skill_id)
    end

    it "name is the training's name in the current language, falling back when that one is blank" do
      training.update!(name_en: "Laser", name_fr: "Laseur")
      cert = create(:certification, user: user, training_session: ts, training: training)
      expect(cert.name).to eq("Laser")
      I18n.with_locale(:fr) { expect(cert.name).to eq("Laseur") }
      cert.training.name_fr = ""
      I18n.with_locale(:fr) { expect(cert.name).to eq("Laser") }
    end

    it "highest_level keeps only the top-level certifications per training" do
      adv = create(:training_session, training: training, level: "Advanced")
      create(:certification, user: user, training_session: ts, training: training, level: "Beginner")
      top = create(:certification, user: create(:user), training_session: adv, training: training, level: "Advanced")
      expect(Certification.highest_level).to eq([top])
    end

    def project_certification(for_user, project_training, level)
      granted = create(:certification, user: for_user, training_session: nil, training: nil, level: level)
      create(:proficient_project_session, certification: granted, user: for_user, level: level,
                                          proficient_project: create(:proficient_project, training: project_training))
      granted
    end

    it "highest_level includes a certification earned only through a proficient project" do
      create(:certification, user: user, training_session: ts, training: training, level: "Beginner")
      other_training = create(:training)
      project_only = project_certification(user, other_training, "Beginner")
      expect(user.certifications.highest_level).to include(project_only)
      expect(user.certifications.highest_level.size).to eq(2)
    end

    it "highest_level ranks a project certification against session ones of the same training" do
      create(:certification, user: user, training_session: ts, training: training, level: "Beginner")
      higher = project_certification(user, training, "Advanced")
      expect(user.certifications.highest_level).to eq([higher])
    end

    it "highest_level ranks a session certification by its session's level, not its own level" do
      advanced_session = create(:training_session, training: training, level: "Advanced")
      beginner_session = create(:training_session, training: training, level: "Beginner")
      by_session = create(:certification, user: user, training_session: advanced_session, training: training, level: "Beginner")
      create(:certification, user: user, training_session: beginner_session, training: training, level: "Advanced")
      expect(user.certifications.highest_level).to eq([by_session])
    end

    it "highest_level drops a training whose levels are all unknown" do
      odd = create(:training_session, training: training, level: "Beginner")
      odd.update_column(:level, nil)
      create(:certification, user: user, training_session: odd, training: training, level: "Beginner")
      expect(user.certifications.highest_level).to eq([])
    end

    it "highest_level skips a certification whose training cannot be found" do
      orphan = create(:certification, user: user, training_session: nil, training: nil, level: "Beginner")
      project_without_training = create(:proficient_project, training: nil)
      create(:proficient_project_session, certification: orphan, user: user, level: "Beginner",
                                          proficient_project: project_without_training)
      create(:certification, user: user, training_session: nil, training: nil, level: "Beginner")
      kept = create(:certification, user: user, training_session: ts, training: training, level: "Beginner")
      expect(user.certifications.highest_level).to eq([kept])
    end

    it "demoted (inactive) certifications disappear from the default scope but not from unscoped" do
      cert = create(:certification, user: user, training_session: ts, training: training)
      cert.update!(active: false)
      expect(user.certifications.reload).to be_empty
      expect(Certification.unscoped.where(id: cert.id)).to exist
    end
  end

  describe "#duplicate_held?" do
    let(:cert) { create(:certification) }

    it "is false for an active certification" do
      expect(cert.duplicate_held?).to be(false)
    end

    it "is false for a deactivated certification when the user holds no other" do
      cert.update!(active: false)
      expect(cert.duplicate_held?).to be(false)
    end

    it "is true for a deactivated certification when an active one of the same training and level exists" do
      cert.update!(active: false)
      create(:certification, user: cert.user, training_session: cert.training_session, level: cert.level)
      expect(cert.duplicate_held?).to be(true)
    end

    it "is true for a deactivated project certification when a session one of the same training is active" do
      project = create(:proficient_project, training: cert.training_session.training)
      granted = create(:certification, user: cert.user, training_session: nil, training: nil, level: cert.level)
      create(:proficient_project_session, certification: granted, user: cert.user, proficient_project: project,
                                          level: cert.level)
      granted.update!(active: false)

      expect(Certification.unscoped.find(granted.id).duplicate_held?).to be(true)
    end

    it "is false when the only other certifications are of another level or another user" do
      cert.update!(active: false)
      create(:certification, user: cert.user, training_session: cert.training_session, level: "Advanced")
      create(:certification, training_session: cert.training_session, level: cert.level)

      expect(cert.duplicate_held?).to be(false)
    end

    it "is false when the training cannot be found" do
      cert.update_columns(active: false, training_session_id: nil)
      expect(Certification.unscoped.find(cert.id).duplicate_held?).to be(false)
    end
  end

  describe "#update_standing!" do
    let(:staff) { create(:user, :admin) }
    let(:certification) { create(:certification) }

    it "keeps the certification unchanged when the user flag cannot be written" do
      # No real input makes this write fail, so the user's write is made to raise at its boundary, once both exist.
      [certification, staff]
      allow_any_instance_of(User).to receive(:save!).and_raise(ActiveRecord::StatementInvalid)
      expect do
        certification.update_standing!({ active: false, demotion_reason: "Unsafe" }, by: staff)
      end.to raise_error(ActiveRecord::StatementInvalid)
      expect(Certification.unscoped.find(certification.id))
        .to have_attributes(active: true, demotion_staff_id: nil, demotion_reason: nil)
    end

    def stored_flag
      User.find(certification.user_id).slice(:flagged, :flag_message).symbolize_keys
    end

    def demote(reason = "Unsafe")
      certification.update_standing!({ active: false, demotion_reason: reason }, by: staff)
    end

    def restore(by: staff)
      certification.update_standing!({ active: true, demotion_reason: "" }, by: by)
    end

    let(:sentence) { "; This user was demoted in '#{certification.training.name_en}' because 'Unsafe'" }

    it "adds the demotion sentence after the flag message the user already had" do
      certification.user.update_columns(flag_message: "Earlier note")

      demote

      expect(stored_flag).to eq(flagged: true, flag_message: "Earlier note#{sentence}")
    end

    it "demotes and restores a user whose flag message is empty in the database" do
      certification.user.update_columns(flag_message: nil)
      demote
      expect(stored_flag).to eq(flagged: true, flag_message: sentence)

      certification.user.update_columns(flag_message: nil)
      restore
      expect(stored_flag).to eq(flagged: false, flag_message: "")
    end

    it "takes only its sentence out on a restore, keeping the rest of the message and the flag" do
      certification.user.update_columns(flag_message: "Earlier note")
      demote

      restore

      expect(stored_flag).to eq(flagged: true, flag_message: "Earlier note")
    end

    it "does not flag again, on a restore, a user who was unflagged while a message remained" do
      certification.user.update_columns(flag_message: "Earlier note")
      demote
      certification.user.update_columns(flagged: false)

      restore

      expect(stored_flag).to eq(flagged: false, flag_message: "Earlier note")
    end

    it "leaves no flag after a restore when the same demotion was applied twice" do
      demote
      demote

      restore

      expect(stored_flag).to eq(flagged: false, flag_message: "")
    end

    it "restores a certification that was taken out of use without flagging the user" do
      certification.deactivate(staff)

      restore

      expect(certification.reload).to be_active
      expect(stored_flag).to eq(flagged: false, flag_message: "")
    end

    it "does not record the person who restores as the one who demoted" do
      demote
      restorer = create(:user, :admin)

      restore(by: restorer)

      expect(certification.reload.demotion_staff_id).not_to eq(restorer.id)
    end

    it "flags a user whose other details would not validate" do
      certification.user.update_columns(username: "not a username")

      demote

      expect(stored_flag).to eq(flagged: true, flag_message: sentence)
    end

    it "raises and writes nothing when the certification cannot be saved" do
      before = stored_flag

      expect { certification.update_standing!({ active: false, level: "Expert" }, by: staff) }
        .to raise_error(ActiveRecord::RecordInvalid)

      expect(Certification.unscoped.find(certification.id)).to have_attributes(active: true, level: "Beginner")
      expect(stored_flag).to eq(before)
    end
  end

  describe "#deactivate" do
    let(:staff) { create(:user, :admin) }
    let(:certification) { create(:certification) }

    def stored
      Certification.unscoped.find(certification.id)
    end

    it "takes the certification out of use, recording that the trainer removed it" do
      expect(certification.deactivate(staff)).to be(true)

      expect(stored).to have_attributes(active: false, demotion_staff_id: staff.id,
                                        demotion_reason: Certification::TRAINER_REMOVED_REASON)
    end

    it "records the reason it is given" do
      certification.deactivate(staff, "Left the team")

      expect(stored).to have_attributes(active: false, demotion_reason: "Left the team")
    end

    it "keeps the reason and the person of a certification already taken out of use" do
      stale = Certification.find(certification.id)
      certification.deactivate(staff, "Unsafe")

      expect(stale.deactivate(create(:user, :staff))).to be(true)

      expect(stored).to have_attributes(active: false, demotion_reason: "Unsafe", demotion_staff_id: staff.id)
    end

    it "refuses a certification that names no member, and leaves it in use" do
      certification.update_columns(user_id: nil)

      expect(Certification.find(certification.id).deactivate(staff)).to be(false)

      expect(stored).to be_active
    end
  end

  describe "#badge_param" do
    let(:certification) { create(:certification) }

    it "is the share token" do
      expect(certification.badge_param).to eq(certification.share_token)
    end

    it "is the id for a row that has no token yet" do
      Certification.where(id: certification.id).update_all(share_token: nil)

      expect(Certification.find(certification.id).badge_param).to eq(certification.id)
    end
  end

  describe "what a certification says about its training",
           mutant_expression: ["Certification#get_name_en", "Certification#get_name_fr",
                               "Certification#get_skill_id"] do
    let(:training) { create(:training, name_en: "Laser", name_fr: "Laseur", skill: create(:skill)) }

    def names_and_skill(certification)
      [certification.get_name_en, certification.get_name_fr, certification.get_skill_id]
    end

    it "is read from the training of its session" do
      session = create(:training_session, training: training)

      expect(names_and_skill(create(:certification, training_session: session, training: training)))
        .to eq(["Laser", "Laseur", training.skill_id])
    end

    it "is read from the training of its proficient project when it has no session" do
      certification = create(:certification, training_session: nil, training: nil)
      create(:proficient_project_session, certification: certification,
                                          proficient_project: create(:proficient_project, training: training))

      expect(names_and_skill(certification)).to eq(["Laser", "Laseur", training.skill_id])
    end
  end

  describe ".for_projects" do
    let(:training) { create(:training) }
    let(:user) { create(:user, :regular_user) }

    def through_project(holder: user, of: training, level: "Beginner")
      certification = create(:certification, user: holder, training_session: nil, training: nil, level: level)
      create(:proficient_project_session, certification: certification, user: holder, level: level,
                                          proficient_project: create(:proficient_project, training: of, level: level))
      certification
    end

    it "is every project certification of the user for the training and level, inactive ones too" do
      held = through_project
      revoked = through_project.tap { |certification| certification.update!(active: false) }
      through_project(holder: create(:user, :regular_user))
      through_project(of: create(:training))
      through_project(level: "Advanced")
      create(:certification, user: user, training: training,
                             training_session: create(:training_session, training: training))

      expect(Certification.for_projects(user.id, training.id, "Beginner")).to contain_exactly(held, revoked)
    end
  end

  describe ".highest_certifications",
           mutant_expression: ["Certification.highest_certifications", "Certification.certifications_with_training",
                               "Certification.preload_by_origin", "Certification.highest_of"] do
    let(:user) { create(:user, :regular_user) }
    let(:training) { create(:training) }

    def certify(level, of: training)
      create(:certification, user: user, level: level, training: of,
                             training_session: create(:training_session, training: of, level: level))
    end

    def levels_listed
      Certification.highest_certifications(user.id).map(&:level)
    end

    [%w[Beginner], %w[Beginner Intermediate], %w[Intermediate Beginner], %w[Beginner Intermediate Advanced],
     %w[Advanced Intermediate Beginner]].each do |levels|
      it "lists the highest of #{levels.join(', ')}" do
        levels.each { |level| certify(level) }

        expect(levels_listed).to eq([%w[Advanced Intermediate Beginner].find { |level| levels.include?(level) }])
      end
    end

    it "lists one certification for each training, however it was earned, with its trainer" do
      laser_trainer, other_trainer = create_list(:user, 2, :staff)
      certify("Beginner")
      project_only = certify_through_project("Intermediate", create(:training), other_trainer)
      higher = certify_through_project("Advanced", training, laser_trainer)

      listed = Certification.highest_certifications(user.id).map { |cert| [cert, cert.trainer] }

      expect(listed).to contain_exactly([higher, laser_trainer], [project_only, other_trainer])
    end

    def certify_through_project(level, of, trainer)
      certification = create(:certification, user: user, training_session: nil, training: nil, level: level)
      create(:proficient_project_session, certification: certification, user: trainer, level: level,
                                          proficient_project: create(:proficient_project, training: of))
      certification
    end
  end

  # Not tied to one method: whoever asks for the highest levels loads the trainings in batches.
  describe "loading the trainings of the highest levels" do
    let(:user) { create(:user, :regular_user) }

    def certify_both_ways
      create(:certification, user: user)
      certification = create(:certification, user: user, training_session: nil, training: nil)
      create(:proficient_project_session, certification: certification, user: user)
    end

    def queries
      count_queries(ignore: %w[SCHEMA]) { user.certifications.reload.highest_level }
    end

    it "takes the same number of queries for more certifications" do
      certify_both_ways
      few = queries

      2.times { certify_both_ways }

      expect(user.certifications.highest_level.size).to eq(6)
      expect(queries).to eq(few)
    end
  end
end
