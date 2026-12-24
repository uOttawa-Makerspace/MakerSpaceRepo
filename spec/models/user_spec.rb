require "rails_helper"
include BCrypt
include ActiveModel::Serialization

RSpec.describe User, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:space).without_validating_presence }
    end

    context "has_one" do
      it { should have_one(:rfid) }
    end

    context "accepts_nested_attributes_for" do
      it { should accept_nested_attributes_for(:repositories) }
    end

    context "has_and_belongs_to_many" do
      it { should have_and_belong_to_many(:repositories) }
      it { should have_and_belong_to_many(:training_sessions) }
    end

    context "has_many" do
      it { should have_many(:upvotes) }
      it { should have_many(:comments) }
      it { should have_many(:certifications) }
      it { should have_many(:lab_sessions) }
      it { should have_many(:project_proposals) }
      it { should have_many(:project_joins) }
      it { should have_many(:printer_sessions) }
      it { should have_many(:volunteer_hours) }
      it { should have_many(:volunteer_task_joins) }
      it { should have_many(:training_sessions) }
      it { should have_many(:announcements) }
      it { should have_many(:questions) }
      it { should have_many(:exams) }
      it { should have_many(:volunteer_task_requests) }
      it { should have_many(:cc_moneys) }
      it { should have_many(:programs) }
      it { should have_many(:orders) }
      it { should have_many(:order_items) }
      it { should have_many(:project_kits) }
      it { should have_many(:learning_module_tracks) }
      it { should have_many(:shadowing_hours) }
      it { should have_many(:staff_spaces) }
      it { should have_many(:staff_availabilities) }
      it { should have_many(:job_orders) }
    end
  end

  describe "a name as it is stored" do
    let(:untidy) { " \tAnn \r\n Marie\u00A0  Lee\n" }

    it "is squished when it is written" do
      user = create(:user, :regular_user, name: untidy)

      expect([user.name, user.reload.name]).to eq(["Ann Marie Lee", "Ann Marie Lee"])
    end

    it "is left as stored until the name itself is written" do
      user = create(:user, :regular_user)
      # Plain SQL: the model's own writers would squish it
      User.where(id: user.id).update_all(["name = ?", "Ann  Lee "])

      user.reload.update!(description: "Still the same name")

      expect(user.reload.name).to eq("Ann  Lee ")
    end

    it "is still required when only spaces are given" do
      user = build(:user, :regular_user, name: " \n ")

      expect(user).not_to be_valid
      expect(user.errors.of_kind?(:name, :blank)).to be(true)
    end

    it "stays nil when there is none" do
      expect(build(:user, :regular_user, name: nil).name).to be_nil
    end
  end

  describe "validation" do
    context "avatar" do
      it "should not be valid (wrong filetype)" do
        user = build(:user, :regular_user_with_broken_avatar)
        expect(user.valid?).to be_falsey
      end

      it "should be valid" do
        user = build(:user, :regular_user)
        expect(user.valid?).to be_truthy
      end

      it "should be valid" do
        user = build(:user, :regular_user_with_avatar)
        expect(user.valid?).to be_truthy
      end
    end

    context "name" do
      it { should validate_length_of(:name).is_at_most(50) }
      it { should validate_presence_of(:name) }
    end

    context "username" do
      it { should_not allow_value("gds%%$32").for(:username) }
      it { should allow_value("johndoe").for(:username) }
      it { should validate_length_of(:username).is_at_most(20) }
      it { should validate_presence_of(:username) }
      context "uniqueness" do
        # The matcher saves its subject as the existing row: it needs a valid name and username.
        subject { build(:user, :regular_user) }

        it { should validate_uniqueness_of(:username).ignoring_case_sensitivity }
      end
    end

    context "a missing or blank name or username" do
      let(:user) { create(:user, :regular_user) }

      [[:name, nil], [:name, " \t"], [:username, nil], [:username, "  "]].each do |column, value|
        it "is refused by validation and by the database (#{column}: #{value.inspect})" do
          stored = user.attributes.slice("name", "username")

          expect(user.update(column => value)).to be(false)
          expect(user.errors[column]).to be_present
          error = value.nil? ? ActiveRecord::NotNullViolation : ActiveRecord::CheckViolation
          expect do
            User.transaction(requires_new: true) { user.update_column(column, value) } # rubocop:disable Rails/SkipsModelValidations -- a stored value the model would refuse, to reach the database constraint
          end.to raise_error(error)
          expect(user.reload.attributes.slice("name", "username")).to eq(stored)
        end
      end
    end

    context "email" do
      it { should validate_presence_of(:email) }
      context "uniqueness" do
        # The matcher saves its subject as the existing row: it needs a valid name and username.
        subject { build(:user, :regular_user) }

        it { should validate_uniqueness_of(:email).ignoring_case_sensitivity }
      end
    end

    context "how_heard_about_us" do
      it { should validate_length_of(:how_heard_about_us).is_at_most(250) }
    end

    context "read_and_accepted_waiver_form" do
      it { should_not allow_value(false).for(:read_and_accepted_waiver_form) }
      it { should allow_value(true).for(:read_and_accepted_waiver_form) }
    end

    context "password" do
      it { should_not allow_value("abc").for(:password) }
      # The column holds only a bcrypt hash: even a strong plaintext is refused.
      it { should_not allow_value("aJ2^6amjseHvD#FtV").for(:password).with_message("is not stored as a hash") }
      it { should allow_value(TEST_USER_PASSWORD_HASH).for(:password) }
      it { should validate_presence_of(:password) }
    end

    context "gender" do
      it { should_not allow_value("Something else").for(:gender) }
      it do
        should allow_value(
                 "Male",
                 "Female",
                 "Other",
                 "Prefer not to specify",
                 "unknown"
               ).for(:gender)
      end
      it { should validate_presence_of(:gender) }
    end

    context "faculty student" do
      subject { build(:user, :student, faculty: nil) }
      it { should validate_presence_of(:faculty) }
    end

    context "faculty non-student" do
      subject { build(:user, :regular_user, faculty: nil) }
      it { should_not validate_presence_of(:faculty) }
    end

    context "program student" do
      subject { build(:user, :student, program: nil) }
      it { should validate_presence_of(:program) }
    end

    context "program non-student" do
      subject { build(:user, :regular_user, program: nil) }
      it { should_not validate_presence_of(:program) }
    end

    context "year_of_study student" do
      subject { build(:user, :student, year_of_study: nil) }
      it { should validate_presence_of(:year_of_study) }
    end

    context "year_of_study non-student" do
      subject { build(:user, :regular_user, year_of_study: nil) }
      it { should_not validate_presence_of(:year_of_study) }
    end

    context "identity" do
      # A new account with a uOttawa email may choose any identity (see user_uottawa_affiliation_spec.rb).
      subject { build(:user) }

      it { should validate_presence_of(:identity) }
      it { should_not allow_value("Something else").for(:identity) }
      it do
        should allow_value(
                 "grad",
                 "undergrad",
                 "faculty_member",
                 "staff_member",
                 "community_member",
                 "unknown"
               ).for(:identity)
      end
    end
  end

  describe "scopes" do
    describe ".key_assignable" do
      it "includes staff and admins, and anyone with a key request, and nobody else" do
        staff = create(:user, :staff)
        admin = create(:user, :admin)
        requester = create(:user)
        create(:key_request, :all_questions_answered, user: requester, supervisor: admin, space: create(:space))
        bystander = create(:user)

        expect(User.key_assignable).to include(staff, admin, requester)
        expect(User.key_assignable).not_to include(bystander)
      end
    end

    context "#students" do
      it "should return students" do
        expect {
          5.times { create(:user, :student) }
        }.to change { User.students.count }.by(5)
      end
    end

    context "#no_waiver_users" do
      it "should return nothing" do
        expect(User.no_waiver_users.count).to eq(0)
      end
    end

    context "#active" do
      it "should return all active users" do
        initial_count = User.active.count
        expect(User.active.count).to eq(initial_count)
      end

      it "should not include inactive users" do
        active_count = User.active.count
        create(:user, :admin, active: false)
        expect(User.active.count).to eq(active_count)
      end
    end

    context "#unknown_identity" do
      it "should return 0 users initially" do
        initial_count = User.unknown_identity.count
        expect(User.unknown_identity.count).to eq(initial_count)
      end

      it "should return 1 user after creating one" do
        expect {
          create(:user, :admin, identity: "unknown")
        }.to change { User.unknown_identity.count }.by(1)
      end
    end
  end

  describe "model methods" do
    context "#web_address" do
      it "is the address when the user has an http or https one, including an accented path or host" do
        ["https://example.org/me", "http://example.org", "HTTPS://Example.org", "https://a.org/\u00e9",
         "https://m\u00fcnchen.de/x"].each do |value|
          expect(build(:user, url: value).web_address).to eq(value)
        end
      end

      it "is nil for no address, a non-web scheme, or a host-less value" do
        bad = ["", nil, "javascript:alert(1)", "data:text/html,x", "ftp://example.org", "https://", "https:///x"]
        bad.each do |value|
          expect(build(:user, url: value).web_address).to be_nil, "expected #{value.inspect} to give no address"
        end
      end
    end

    context "#display_avatar" do
      it "gets the avatar as a WebP variant of the upload" do
        user = create(:user, :regular_user_with_avatar)
        expect(user.display_avatar.blob).to eq(user.avatar.blob)
        expect(user.display_avatar.filename.to_s).to eq("avatar.webp")
      end

      it "should get the default avatar" do
        user = create(:user, :regular_user)
        expect(user.display_avatar).to eq("/default-avatar.png")
      end
    end

    context "#username_or_email" do
      it "should return nothing" do
        create(:user, :regular_user, email: "a@gmail.com")
        expect(User.username_or_email("abc")).to be_nil
      end

      it "should return the user (by email)" do
        user = create(:user, :regular_user)
        expect(User.username_or_email(user.email).id).to eq(user.id)
      end

      it "should return the user (by username)" do
        user = create(:user, :regular_user)
        expect(User.username_or_email(user.username).id).to eq(user.id)
      end
    end

    context "#authenticate" do
      it "should return nothing" do
        create(:user, :regular_user, email: "a@gmail.com")
        expect(User.authenticate("a@gmail.com", "somethingelse")).to be_nil
      end

      it "should return the user" do
        user = create(:user, :regular_user, email: "a@gmail.com")
        expect(User.authenticate("a@gmail.com", "asa32A353#").id).to eq(user.id)
      end
    end

    context "#student?" do
      it "should return false" do
        user = create(:user, :regular_user)
        expect(user.student?).to be_falsey
      end

      it "should return true" do
        user = create(:user, :student)
        expect(user.student?).to be_truthy
      end
    end

    context "#admin?" do
      it "should return false" do
        user = create(:user, :regular_user)
        expect(user.admin?).to be_falsey
      end

      it "should return true" do
        user = create(:user, :admin)
        expect(user.admin?).to be_truthy
      end
    end

    context "#staff?" do
      it "should return false" do
        user = create(:user, :regular_user)
        expect(user.staff?).to be_falsey
      end

      it "should return true" do
        user = create(:user, :staff)
        expect(user.staff?).to be_truthy
      end
    end

    context "#volunteer?" do
      it "should return false" do
        user = create(:user, :regular_user)
        expect(user.volunteer?).to be_falsey
      end

      it "should return true" do
        user = create(:user, :volunteer_with_volunteer_program)
        expect(user.volunteer?).to be_truthy
      end
    end

    context "#dev_program?" do
      it "should return false" do
        user = create(:user, :regular_user)
        expect(user.dev_program?).to be_falsey
      end

      it "should return true" do
        user = create(:user, :volunteer_with_dev_program)
        expect(user.dev_program?).to be_truthy
      end
    end

    context "#internal?" do
      it "should return false" do
        user = create(:user, :regular_user)
        expect(user.internal?).to be_falsey
      end

      it "should return true" do
        user = create(:user, :student)
        expect(user.internal?).to be_truthy
      end
    end

    context "#location" do
      it "should return no sign in yet" do
        user = create(:user, :regular_user)
        expect(user.location).to eq("no sign in yet")
      end

      it "should return makerspace" do
        user = create(:user, :regular_user)
        space = create(:space)
        LabSession.create(user: user, space: space)
        expect(user.location).to eq(space.name)
      end
    end

    context "#get_total_cc" do
      it "should return 0" do
        user = create(:user, :regular_user)
        expect(user.get_total_cc).to eq(0)
      end

      it "should return 100" do
        user = create(:user, :regular_user)
        create(:cc_money, :hundred, user_id: user.id)
        expect(user.get_total_cc).to eq(100)
      end
    end

    context "#get_total_hours" do
      it "should return 0 hours" do
        create(:volunteer_hour, :not_approved1)
        expect(User.last.get_total_hours).to eq(0)
      end

      it "should return 15 hours" do
        create(:volunteer_hour, :approved1)
        expect(User.last.get_total_hours).to eq(10)
      end

      it "reads as a zero decimal for a user without any hours" do
        total = create(:user, :regular_user).get_total_hours
        expect(total).to be_a(BigDecimal)
        expect(total.to_s).to eq("0.0")
      end

      it "totals in one query" do
        user = create(:user, :regular_user)
        create(:volunteer_hour, :approved1, user: user)
        expect(count_queries(ignore: %w[SCHEMA], cached: true) { user.get_total_hours }).to eq(1)
      end

      it "adds up only the approved hours of that user" do
        user = create(:user, :regular_user)
        create(:volunteer_hour, :approved1, user: user)
        create(:volunteer_hour, :approved1, user: user)
        create(:volunteer_hour, :not_approved1, user: user)
        create(:volunteer_hour, :not_processed, user: user)
        create(:volunteer_hour, :approved1)
        expect(user.get_total_hours).to eq(20)
        expect(user.get_total_hours).to be_a(BigDecimal)
      end
    end

    context "#get_total_cc" do
      it "should return 100" do
        user = create(:user, :regular_user)
        create(:cc_money, :hundred, user_id: user.id)
        expect(user.get_total_cc).to eq(100)
      end
    end

    context "#remaining_trainings" do
      it "should get the two remaining trainings" do
        user = create(:user, :admin)
        training1 = create(:training)
        training2 = create(:training)
        expect(user.remaining_trainings.ids).to include(training1.id)
        expect(user.remaining_trainings.ids).to include(training2.id)
      end

      it "should get the remaining training" do
        user = create(:user, :admin)
        training = create(:training)
        create(:certification, user_id: user.id)
        expect(user.remaining_trainings.map(&:id)).to include(training.id)
      end
    end

    context "#shop_fundamentals_certified?" do
      let(:user) { create(:user, :regular_user) }
      let(:fundamentals) { create(:training, name_en: "Makerspace Shop Fundamentals") }

      it "is false with no certification, or only one in another training" do
        expect(user.shop_fundamentals_certified?).to be(false)
        create(:certification, user: user)
        expect(user.shop_fundamentals_certified?).to be(false)
      end

      it "is true for an active certification from a session of a training named Shop Fundamentals, in any case" do
        fundamentals.update!(name_en: "SHOP FUNDAMENTALS")
        create(:certification, user: user, training: fundamentals)
        expect(user.shop_fundamentals_certified?).to be(true)
      end

      it "is true for a certification earned through a Shop Fundamentals proficient project" do
        cert = create(:certification, user: user, training_session: nil)
        create(:proficient_project_session, certification: cert, user: user,
                                            proficient_project: create(:proficient_project, training: fundamentals))
        expect(user.shop_fundamentals_certified?).to be(true)
      end

      it "is false once that certification is deactivated" do
        cert = create(:certification, user: user, training: fundamentals)
        cert.deactivate(create(:user, :staff))
        expect(user.shop_fundamentals_certified?).to be(false)
      end
    end

    context "#signed_walk_in_safety_sheet?" do
      it "is true once the user signed a walk-in safety sheet in any space" do
        user = create(:user, :regular_user)
        expect(user.signed_walk_in_safety_sheet?).to be(false)
        create(:walk_in_safety_sheet, :is_adult, user: user)
        expect(user.signed_walk_in_safety_sheet?).to be(true)
      end
    end

    context "#has_requirements?" do
      it "should be false" do
        user = create(:user, :regular_user)
        create(:training_requirement, :"3d_printing")
        expect(user.has_requirements?(TrainingRequirement.all)).to be_falsey
      end

      it "should be true" do
        user = create(:user, :regular_user)
        cert = create(:certification, :"3d_printing", user_id: user.id, level: "Beginner")
        create(:training_requirement, :"3d_printing", training_id: cert.training.id, level: "Beginner")
        expect(user.has_requirements?(TrainingRequirement.all)).to be_truthy
      end

      it "should be true" do
        user = create(:user, :regular_user)
        cert = create(:certification, :"3d_printing", user_id: user.id, level: "Intermediate")
        create(:training_requirement, :"3d_printing", training_id: cert.training.id, level: "Intermediate")
        cert = create(:certification, :basic_training, user_id: user.id, level: "Advanced")
        create(:training_requirement, :basic_training, training_id: cert.training.id, level: "Advanced")
        expect(user.has_requirements?(TrainingRequirement.all)).to be_truthy
      end

      it "should be false" do
        user = create(:user, :regular_user)
        cert = create(:certification, :"3d_printing", user_id: user.id, level: "Beginner")
        create(:training_requirement, :"3d_printing", training_id: cert.training.id, level: "Intermediate")
        expect(user.has_requirements?(TrainingRequirement.all)).to be_falsey
      end

      it "should be false" do
        user = create(:user, :regular_user)
        create(:certification, :basic_training, user_id: user.id, level: "Beginner")
        create(:training_requirement, :"3d_printing", level: "Beginner")
        expect(user.has_requirements?(TrainingRequirement.all)).to be_falsey
      end

      it "gives the same answers from the held training levels read once" do
        user = create(:user, :regular_user)
        cert = create(:certification, :"3d_printing", user_id: user.id, level: "Beginner")
        met = create(:training_requirement, :"3d_printing", training_id: cert.training.id, level: "Beginner")
        unmet = create(:training_requirement, :"3d_printing", training_id: cert.training.id, level: "Intermediate")
        held = user.held_training_levels

        expect(held).to eq(Set[[cert.training.id, "Beginner"]])
        expect(user.has_requirements?([met], held)).to be(true)
        expect(user.has_requirements?([met, unmet], held)).to be(false)
      end
    end
  end

  # ===========================================================================
  # Chunk 9 characterization additions (identity subsystem).
  # ===========================================================================
  describe "soft delete vs active flag (default_scope)" do
    let!(:live) { create(:user, :regular_user) }
    let!(:gone) { create(:user, :regular_user, deleted: true) }
    let!(:idle) { create(:user, :regular_user, active: false) }

    it "default scope hides deleted users from counts, where and find" do
      expect(User.where(id: [live.id, gone.id, idle.id])).to contain_exactly(live, idle)
      expect { User.find(gone.id) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(User.find_by(id: gone.id)).to be_nil
      expect(User.exists?(gone.id)).to be(false)
    end

    it "unscoped brings deleted users back" do
      expect(User.unscoped.find(gone.id)).to eq(gone)
      expect(User.unscoped.where(id: [live.id, gone.id, idle.id]).count).to eq(3)
    end

    it "`active` is an independent flag: the :active scope drops inactive but default scope keeps them" do
      expect(User.active.where(id: [live.id, idle.id, gone.id])).to contain_exactly(live)
      expect(User.where(id: idle.id)).to contain_exactly(idle)
    end

    it "a user can be both deleted and active (the flags do not interact)" do
      expect(gone.active).to be(true)
      expect(User.unscoped.active.where(id: gone.id)).to contain_exactly(gone)
    end

    it "lookup helpers never return deleted users" do
      expect(User.username_or_email(gone.username)).to be_nil
      expect(User.username_or_email(gone.email)).to be_nil
      expect(User.find_by_username(gone.username)).to be_nil
      expect(User.authenticate(gone.username, "asa32A353#")).to be_nil
    end

    it "lookup helpers do return inactive users" do
      expect(User.username_or_email(idle.username)).to eq(idle)
      expect(User.authenticate(idle.username, "asa32A353#")).to eq(idle)
    end

    it "associated records of a deleted user still load their user as nil-less via unscoped joins" do
      order = Order.create!(user: gone)
      expect(Order.find(order.id).user).to be_nil
    end

    it "the staff and students scopes also respect the default scope" do
      staff_gone = create(:user, :staff, deleted: true)
      expect(User.staff).not_to include(staff_gone)
      expect(User.unscoped.staff).to include(staff_gone)
    end

    it "uniqueness validation uses unscoped queries: deleted rows still reserve username and email" do
      clone = build(:user, :regular_user, username: gone.username.upcase, email: gone.email)
      expect(clone).not_to be_valid
      expect(clone.errors.attribute_names).to include(:username, :email)
    end
  end

  describe "#can_work_in?" do
    let(:assigned) { create(:space) }
    let(:elsewhere) { create(:space) }
    let(:staff) { create(:user, :staff).tap { |u| StaffSpace.create!(user: u, space: assigned) } }

    it "lets staff work in any space, whatever spaces they are assigned to" do
      expect(staff.can_work_in?(assigned)).to be(true)
      expect(staff.can_work_in?(elsewhere)).to be(true)
      expect(create(:user, :staff).can_work_in?(elsewhere)).to be(true)
    end

    it "lets a regular user with no assignments work in no space" do
      expect(create(:user, :regular_user).can_work_in?(elsewhere)).to be(false)
    end

    it "lets an admin with no assignments work in any space" do
      expect(create(:user, :admin).can_work_in?(elsewhere)).to be(true)
    end
  end

  describe "#current_space" do
    let!(:first_space) { create(:space) }
    let!(:second_space) { create(:space) }
    let(:staff) { create(:user, :staff) }

    it "is the saved space when the user may work in it" do
      [second_space, first_space].each { |s| StaffSpace.create!(user: staff, space: s) }
      staff.update_columns(space_id: second_space.id)
      expect(staff.current_space).to eq(second_space)
    end

    it "is the saved space even when the staff member is not assigned to it" do
      saved = create(:space)
      staff.update_columns(space_id: saved.id)
      expect(staff.current_space).to eq(saved)
    end

    it "is the lowest-id space for staff with no saved space, assigned or not" do
      expect(staff.current_space).to eq(Space.order(:id).first)
    end

    it "is nil when no space exists" do
      Space.where(id: [first_space.id, second_space.id]).delete_all
      expect(Space.none?).to be(true)
      expect(staff.current_space).to be_nil
    end

    it "is the lowest-id space for an admin with no saved space" do
      expect(create(:user, :admin).current_space).to eq(Space.order(:id).first)
    end
  end

  describe ".assign_spaces_to!" do
    let(:space) { create(:space) }
    let(:other) { create(:space) }
    let(:first) { create(:user, :staff) }
    let(:second) { create(:user, :staff) }

    it "sets the spaces of the staff members given, leaves the others' alone and skips users who are not staff" do
      regular = create(:user, :regular_user)
      not_given = create(:user, :staff)
      StaffSpace.create!(user: not_given, space: other)
      described_class.assign_spaces_to!({ first.id.to_s => [space.id.to_s], second.id.to_s => [space.id, other.id, 0],
                                          regular.id.to_s => [space.id], "0" => [space.id] })
      expect(first.staff_spaces.pluck(:space_id)).to eq([space.id])
      expect(second.staff_spaces.pluck(:space_id)).to contain_exactly(space.id, other.id)
      expect(regular.staff_spaces).to be_empty
      expect(not_given.staff_spaces.pluck(:space_id)).to eq([other.id])
    end

    it "changes nobody and names the user when a later user's space does not exist" do
      StaffSpace.create!(user: first, space: other)
      missing = Space.maximum(:id) + 1000
      expect { described_class.assign_spaces_to!({ first.id => [space.id], second.id => [missing] }) }
        .to raise_error(User::SpacesNotAssignedError) { |error| expect(error.user).to eq(second) }
      expect(first.staff_spaces.pluck(:space_id)).to eq([other.id])
      expect(second.staff_spaces).to be_empty
    end

    # Each member's row is locked in turn, so the order is the one every change of several members uses. The first
    # member reached is the one a refusal names.
    it "takes admins first, then the others, each by id" do
      lower = first
      higher = second
      admin = create(:user, :admin)
      User.where(id: lower.id).update_all(updated_at: Time.current) # stored behind the others
      read_rows_in_stored_order
      missing = Space.maximum(:id).to_i + 1000
      named_first = lambda do |*users|
        described_class.assign_spaces_to!(users.to_h { |user| [user.id.to_s, [missing.to_s]] })
      rescue User::SpacesNotAssignedError => e
        e.user
      end

      expect(named_first.call(higher, lower, admin)).to eq(admin)
      expect(named_first.call(higher, lower)).to eq(lower)
    end
  end

  describe "#add_spaces!" do
    it "adds the missing spaces and keeps the ones already assigned" do
      kept = create(:space)
      added = create(:space)
      staff = create(:user, :staff)
      StaffSpace.create!(user: staff, space: kept)
      staff.add_spaces!([kept.id, added.id])
      expect(staff.staff_spaces.pluck(:space_id)).to contain_exactly(kept.id, added.id)
    end

    it "adds nothing and names the user when a chosen space does not exist" do
      space = create(:space)
      staff = create(:user, :staff)
      expect { staff.add_spaces!([space.id, 0]) }.to raise_error(User::SpacesNotAssignedError) { |e| expect(e.user).to eq(staff) }
      expect(staff.staff_spaces).to be_empty
    end
  end

  describe "#assign_spaces!" do
    let(:kept) { create(:space) }
    let(:dropped) { create(:space) }
    let(:staff) { create(:user, :staff).tap { |u| [kept, dropped].each { |s| StaffSpace.create!(user: u, space: s) } } }

    it "adds the missing spaces and removes the others" do
      added = create(:space)
      staff.assign_spaces!([kept.id, added.id])
      expect(staff.staff_spaces.pluck(:space_id)).to contain_exactly(kept.id, added.id)
    end

    it "keeps the saved space even when it is a removed one, since staff work in any space" do
      staff.update_columns(space_id: dropped.id)
      staff.assign_spaces!([kept.id])
      expect(staff.reload.space_id).to eq(dropped.id)
    end

    it "keeps a saved space that stays assigned" do
      staff.update_columns(space_id: kept.id)
      staff.assign_spaces!([kept.id])
      expect(staff.reload.space_id).to eq(kept.id)
    end

    it "keeps an admin's saved space, since admins work in any space" do
      admin = create(:user, :admin)
      StaffSpace.create!(user: admin, space: dropped)
      admin.update_columns(space_id: dropped.id)
      admin.assign_spaces!([])
      expect(admin.reload.space_id).to eq(dropped.id)
    end

    it "keeps the existing rows, creates one row per missing space and ignores repeated ids" do
      existing = staff.staff_spaces.order(:id).pluck(:id, :space_id, :color)
      added = create(:space)
      staff.assign_spaces!([kept.id, added.id, added.id, kept.id])
      expect(staff.staff_spaces.where(space_id: kept.id).pluck(:id, :space_id, :color)).to eq([existing.first])
      expect(staff.staff_spaces.where(space_id: added.id).count).to eq(1)
    end

    it "gives a newly assigned space a calendar colour" do
      added = create(:space)
      staff.assign_spaces!([added.id])
      expect(staff.staff_spaces.find_by(space_id: added.id).color).to match(StaffSpace::COLOR_FORMAT)
    end

    it "runs the same number of queries whether one or five assigned spaces are kept" do
      spaces = create_list(:space, 5)
      one = create(:user, :staff).tap { |u| StaffSpace.create!(user: u, space: spaces.first) }
      five = create(:user, :staff).tap { |u| spaces.each { |s| StaffSpace.create!(user: u, space: s) } }
      expect(count_queries { five.assign_spaces!(spaces.map(&:id)) })
        .to eq(count_queries { one.assign_spaces!([spaces.first.id]) })
    end

    it "does not fail when the same space is assigned by someone else at the same time" do
      added = create(:space)
      staff
      inserted = false
      racer = lambda do |*, payload|
        next if inserted || payload[:name] == "SCHEMA" || payload[:sql] !~ /\ASELECT .*"staff_spaces"/

        inserted = true
        StaffSpace.connection.execute(
          "INSERT INTO staff_spaces (user_id, space_id, color, created_at, updated_at) " \
          "VALUES (#{staff.id}, #{added.id}, '#123456', now(), now())"
        )
      end
      ActiveSupport::Notifications.subscribed(racer, "sql.active_record") { staff.assign_spaces!([added.id]) }
      expect(staff.staff_spaces.where(space_id: added.id).pluck(:color)).to eq(["#123456"])
    end
  end

  describe "role predicates" do
    it "pins admin?/staff? by the role column" do
      expect(build(:user, role: "admin")).to have_attributes(admin?: true, staff?: true)
      expect(build(:user, role: "staff")).to have_attributes(admin?: false, staff?: true)
      expect(build(:user, role: "volunteer")).to have_attributes(admin?: false, staff?: false)
      expect(build(:user, role: "regular_user")).to have_attributes(admin?: false, staff?: false)
      expect(build(:user, role: nil)).to have_attributes(admin?: false, staff?: false)
    end

    it "regular_user? holds for the regular_user role only" do
      expect(build(:user, role: "regular_user").regular_user?).to be(true)
      %w[admin staff volunteer].push(nil).each do |role|
        expect(build(:user, role: role).regular_user?).to be(false)
      end
    end

    it "the volunteer role does not make volunteer? true; only the Volunteer program does" do
      v = create(:user, role: "volunteer")
      expect(v.volunteer?).to be(false)
      v.programs.create!(program_type: Program::VOLUNTEER)
      expect(v.volunteer?).to be(true)
    end

    it "teams_program?" do
      u = create(:user, :regular_user)
      expect(u.teams_program?).to be(false)
      u.programs.create!(program_type: Program::TEAMS)
      expect(u.teams_program?).to be(true)
    end

    it "can_request_keys? admits staff, admins and Teams program members only" do
      expect(build(:user, :staff).can_request_keys?).to be(true)
      expect(build(:user, :admin).can_request_keys?).to be(true)
      expect(create(:user, :volunteer_with_volunteer_program).can_request_keys?).to be(false)
      member = create(:user, :regular_user)
      expect(member.can_request_keys?).to be(false)
      member.programs.create!(program_type: Program::TEAMS)
      expect(member.can_request_keys?).to be(true)
    end

    it "validates role inclusion, allowing blank" do
      expect(build(:user, role: "superuser")).not_to be_valid
      expect(build(:user, role: "")).to be_valid
      expect(build(:user, role: nil)).to be_valid
    end

    it "the staff scope returns admin and staff only" do
      a = create(:user, :admin)
      s = create(:user, :staff)
      v = create(:user, :volunteer)
      r = create(:user, :regular_user)
      expect(User.staff.where(id: [a.id, s.id, v.id, r.id])).to contain_exactly(a, s)
    end

    it "the volunteers scope joins programs" do
      v = create(:user, :regular_user)
      v.programs.create!(program_type: Program::VOLUNTEER)
      create(:user, :volunteer)
      expect(User.volunteers).to contain_exactly(v)
    end

    it "pins the constants" do
      expect(User::ROLES).to eq(%w[regular_user admin staff volunteer])
      expect(User::MAX_AUTH_ATTEMPTS).to eq(5)
      expect(User::LOCK_DURATION).to eq(5.minutes)
      expect(User::ALLOWED_AVATAR_TYPES).to eq(%w[image/jpeg image/png image/webp image/gif])
    end
  end

  describe "additional validations" do
    it "rejects html special characters in name" do
      expect(build(:user, name: "A<b>")).not_to be_valid
      expect(build(:user, name: 'A"B')).not_to be_valid
      expect(build(:user, name: "A&B")).not_to be_valid
      expect(build(:user, name: "Zoë O'Neil-Smith")).to be_valid
    end

    it "accepts accented usernames but not punctuation or spaces" do
      expect(build(:user, username: "josé123")).to be_valid
      expect(build(:user, username: "jo.se")).not_to be_valid
      expect(build(:user, username: "jo se")).not_to be_valid
    end

    it "normalizes email by stripping and downcasing" do
      u = create(:user, email: "  MiXed@Example.COM ")
      expect(u.email).to eq("mixed@example.com")
    end

    it "rejects an email that is not an address, on create" do
      %w[not-an-email a@ @b.ca a@@b.ca].each do |bad|
        user = build(:user, email: bad)
        expect(user).not_to be_valid, "expected #{bad.inspect} to be rejected"
        expect(user.errors[:email]).to be_present
      end
      expect(build(:user, email: "")).not_to be_valid
      expect(build(:user, email: "first.last+tag@uottawa.ca")).to be_valid
    end

    it "checks the email format on update only when the email changes" do
      u = create(:user)
      u.email = "not-an-email"
      expect(u).not_to be_valid
      expect(u.errors[:email]).to be_present

      u = create(:user)
      u.email = "someone@mail.com"
      expect(u).to be_valid

      stored = create(:user)
      stored.update_columns(email: "odd-stored-address")
      stored = User.find(stored.id)
      stored.name = "Renamed"
      expect(stored).to be_valid
      expect(stored.save).to be true
    end

    it "the waiver is required on create only" do
      u = create(:user)
      u.read_and_accepted_waiver_form = false
      expect(u).to be_valid
    end

    it "url must be http(s) or blank" do
      expect(build(:user, url: "https://example.com/x")).to be_valid
      expect(build(:user, url: "")).to be_valid
      expect(build(:user, url: "ftp://example.com")).not_to be_valid
      expect(build(:user, url: "javascript:alert(1)")).not_to be_valid
    end

    it "student_id is 7-12 digits for students, unchecked otherwise" do
      base = { identity: "undergrad", faculty: "Engineering", program: "X", year_of_study: 1 }
      expect(build(:user, **base, student_id: "1234567")).to be_valid
      expect(build(:user, **base, student_id: "123456")).not_to be_valid
      expect(build(:user, **base, student_id: "12345678901234")).not_to be_valid
      expect(build(:user, **base, student_id: "12345a789")).not_to be_valid
      expect(build(:user, **base, student_id: "")).not_to be_valid
      expect(build(:user, **base, student_id: nil)).not_to be_valid
      expect(build(:user, identity: "community_member", student_id: "abc")).to be_valid
    end

    it "a student must give a student id on create and when identity or id changes, but an older row without one stays saveable" do
      base = { faculty: "Engineering", program: "X", year_of_study: 1 }
      student = create(:user, identity: "undergrad", **base, student_id: "1234567")
      student.update_columns(student_id: nil)
      student = User.find(student.id)
      expect(student.update(name: "Renamed Student")).to be(true)
      student.student_id = ""
      expect(student).to be_valid

      student.update_columns(student_id: "1234567")
      student = User.find(student.id)
      student.student_id = " "
      expect(student).not_to be_valid
      expect(student.errors[:student_id]).to be_present

      community = create(:user, identity: "community_member", student_id: nil)
      community.identity = "grad"
      community.assign_attributes(base)
      expect(community).not_to be_valid
      expect(community.errors[:student_id]).to be_present
      community.student_id = "1234567"
      expect(community).to be_valid
    end

    it "the missing student id error is the translated required message in English and French" do
      student = build(:user, :student, student_id: "")
      student.valid?
      expect(student.errors[:student_id]).to eq(["This field is required."])
      I18n.with_locale(:fr) do
        student.valid?
        expect(student.errors[:student_id]).to eq(["Ce champ est requis."])
      end
    end

    it "gender and identity must come from their lists" do
      expect(build(:user, gender: "Robot")).not_to be_valid
      User::GENDERS.each { |g| expect(build(:user, gender: g)).to be_valid }
      User::IDENTITIES.each do |i|
        extra = User::STUDENT_IDENTITIES.include?(i) ? { faculty: "Engineering", program: "X", year_of_study: 1, student_id: "1234567" } : {}
        expect(build(:user, identity: i, **extra)).to be_valid
      end
    end

    it "translates French faculty names before validating" do
      u = build(:user, identity: "undergrad", faculty: "Génie", program: "X", year_of_study: 1, student_id: "1234567")
      expect(u).to be_valid
      expect(u.faculty).to eq("Engineering")
    end

    it "'Civil Law'/'Common Law' (also the French 'Droit civil'/'Droit commun') are listed faculties" do
      u = build(:user, identity: "undergrad", faculty: "Droit civil", program: "X", year_of_study: 1, student_id: "1234567")
      expect(u).to be_valid
      expect(u.faculty).to eq("Civil Law")
      expect(build(:user, identity: "undergrad", faculty: "Common Law", program: "X", year_of_study: 1, student_id: "1234567")).to be_valid
    end

    it "a stored faculty or student id outside the rules stays valid until it is changed" do
      u = create(:user, identity: "undergrad", faculty: "Engineering", program: "X", year_of_study: 1, student_id: "1234567")
      u.update_columns(faculty: "Old Faculty", student_id: "1234567890123")
      u = User.find(u.id)
      u.name = "Another Name"
      expect(u).to be_valid
      u.faculty = "Other Faculty"
      expect(u).not_to be_valid
      u.restore_attributes
      u.student_id = "12345"
      expect(u).not_to be_valid
    end

    it "avatar: images pass, a non-image content type fails" do
      u = build(:user, :regular_user_with_avatar)
      expect(u).to be_valid
      expect(build(:user, :regular_user_with_broken_avatar)).not_to be_valid
    end

    it "the password strength rules apply to the plaintext given to pword= as well as to the column" do
      expect(build(:user, password: "abc")).not_to be_valid
      u = create(:user)
      u.pword = "abc"
      expect(u).not_to be_valid
      expect(u.errors[:password]).to be_present
      u.pword = "Xk3#vbN9!qLw"
      expect(u).to be_valid
    end
  end

  describe "authentication internals" do
    let(:u) { create(:user, :regular_user) }

    it "authenticate_password compares against the bcrypt hash" do
      expect(u.authenticate_password("asa32A353#")).to be(true)
      expect(u.authenticate_password("nope")).to be(false)
    end

    it "pword= stores a bcrypt hash and the confirmation" do
      u.pword = "BrandNewPw1!"
      expect(u.password).to start_with("$2")
      expect(u.password_confirmation.to_s).to eq(u.password.to_s)
      expect(u.authenticate_password("BrandNewPw1!")).to be(true)
    end

    it "never saves a password that is not a bcrypt hash, on create or on update" do
      plain = "Xk3#vbN9!qLw"
      newcomer = build(:user, :regular_user, password: plain, password_confirmation: plain)
      expect(newcomer.save).to be(false)
      expect(newcomer.errors[:password]).to include("is not stored as a hash")

      u.password = plain
      u.password_confirmation = plain
      expect(u.save).to be(false)
      expect(u.reload.password).to eq(TEST_USER_PASSWORD_HASH)
    end

    it "saves other changes to an account whose stored password predates this check" do
      u.update_columns(password: "not-a-hash")
      expect(u.reload.update(name: "Renamed Person")).to be(true)
    end

    describe "#choose_password" do
      let(:newcomer) { build(:user, :regular_user, password: nil) }

      it "keeps only the hash of the password and accepts a matching confirmation" do
        newcomer.password_confirmation = "Xk3#vbN9!qLw"
        newcomer.choose_password("Xk3#vbN9!qLw")

        expect(BCrypt::Password.valid_hash?(newcomer.password)).to be(true)
        expect(newcomer.save).to be(true)
        expect(newcomer.reload.authenticate_password("Xk3#vbN9!qLw")).to be(true)
      end

      it "reports a confirmation that does not match" do
        newcomer.password_confirmation = "Xk3#vbN9!qLwx"
        newcomer.choose_password("Xk3#vbN9!qLw")

        expect(newcomer).not_to be_valid
        expect(newcomer.errors[:password_confirmation]).to eq(["Passwords do not match."])
      end

      it "leaves a blank password blank, so it is reported as missing" do
        newcomer.choose_password("")

        expect(newcomer.password).to be_nil
        expect(newcomer).not_to be_valid
        expect(newcomer.errors[:password]).to include("This field is required.")
      end
    end

    it "record_failed_attempt! increments and locks at the 5th failure, emailing the unlock link" do
      freeze_time
      4.times { u.record_failed_attempt! }
      expect(u.reload.locked).to be(false)
      expect { perform_enqueued_jobs { u.record_failed_attempt! } }.to change { ActionMailer::Base.deliveries.size }.by(1)
      u.reload
      expect(u.locked).to be(true)
      expect(u.auth_attempts).to eq(5)
      expect(u.locked_until).to eq(5.minutes.from_now)
      expect(ActionMailer::Base.deliveries.last.subject).to eq("Unlock your MakerRepo Account")
    end

    it "authenticate resets attempts on success and does not check locked" do
      u.update_columns(auth_attempts: 3, locked: true, locked_until: 1.hour.from_now)
      expect(User.authenticate(u.username, "asa32A353#")).to eq(u)
      expect(u.reload.auth_attempts).to eq(0)
      expect(u.locked).to be(true)
    end

    it "authenticate on a wrong password counts the failure" do
      expect(User.authenticate(u.username, "bad")).to be_nil
      expect(u.reload.auth_attempts).to eq(1)
    end

    it "username_or_email trims and downcases" do
      expect(User.username_or_email("  #{u.username.upcase} ")).to eq(u)
      expect(User.username_or_email(u.email.upcase)).to eq(u)
      expect(User.username_or_email(nil)).to be_nil
    end

    it "token is an HS256 JWT with user_id and a 14 day expiry" do
      freeze_time
      payload = JWT.decode(u.token, Rails.application.credentials.secret_key_base, true, algorithm: "HS256").first
      expect(payload["user_id"]).to eq(u.id)
      expect(payload["exp"]).to eq(14.days.from_now.to_i)
    end

    it "send_password_reset emails the reset link with a single purpose-scoped token" do
      expect { u.send_password_reset }.to have_enqueued_mail(MsrMailer, :forgot_password)
      expect { perform_enqueued_jobs }.to change { ActionMailer::Base.deliveries.size }.by(1)
      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to eq([u.email])
      expect(mail.subject).to eq("Reset your MakerRepo password")
      token = CGI.unescape(mail.body.encoded[/reset_password_form\?token=([^"'&\s<]+)/, 1])
      expect(User.find_by_token_for(:password_reset, token)).to eq(u)
    end
  end

  describe "dropdown options" do
    let!(:upper_admin) { create(:user, :admin, name: "Bea Admin") }
    let!(:lower_admin) { create(:user, :admin, name: "adam admin") }
    let!(:upper_staff) { create(:user, :staff, name: "Cy Staff") }
    let!(:lower_staff) { create(:user, :staff, name: "abe staff") }
    let!(:regular) { create(:user, :regular_user, name: "Aaron Regular") }

    it "offers only the admins as [name, id] pairs sorted by name ignoring case" do
      expect(User.admin_options).to eq([["adam admin", lower_admin.id], ["Bea Admin", upper_admin.id]])
    end

    it "offers admins and staff, not other roles, as [name, id] pairs sorted by name ignoring case" do
      expect(User.staff_options).to eq(
        [["abe staff", lower_staff.id], ["adam admin", lower_admin.id],
         ["Bea Admin", upper_admin.id], ["Cy Staff", upper_staff.id]]
      )
    end
  end

  describe ".by_name" do
    let!(:upper_mia) { create(:user, name: "Mia Quill") }
    let!(:zed) { create(:user, name: "Zed Quill") }
    let!(:lower_mia) { create(:user, name: "mia quill") }
    let!(:adam) { create(:user, name: "adam Quill") }

    it "sorts by name ignoring case, then by id for the same name" do
      expect(User.where(id: [upper_mia, zed, lower_mia, adam]).by_name).to eq([adam, upper_mia, lower_mia, zed])
    end

    it "sorts the rows of a join the same way" do
      [zed, lower_mia, adam, upper_mia].each { |user| create(:volunteer_hour, user_id: user.id) }
      create(:volunteer_hour, user_id: adam.id)
      expect(User.joins(:volunteer_hours).by_name.to_a.uniq).to eq([adam, upper_mia, lower_mia, zed])
    end

    it "sorts a once-each list picked with a subquery, which SELECT DISTINCT would not allow" do
      [zed, lower_mia, adam, upper_mia].each { |user| 2.times { create(:volunteer_hour, user_id: user.id) } }
      expect(User.where(id: VolunteerHour.select(:user_id)).by_name).to eq([adam, upper_mia, lower_mia, zed])
      distinct_sorted = User.joins(:volunteer_hours).distinct.by_name
      expect { distinct_sorted.to_a }.to raise_error(ActiveRecord::StatementInvalid, /DISTINCT/)
    end

    it "keeps the order after a limit and a plucked column" do
      first_two = User.where(id: [upper_mia, zed, lower_mia, adam]).by_name.limit(2)
      expect(first_two.pluck(:name)).to eq(["adam Quill", "Mia Quill"])
    end
  end

  describe ".matching_picker_text" do
    it "keeps the users a picker would find for the viewer by the text, and every user for a blank one" do
      zola = create(:user, name: "Zola Emile", username: "milesone")
      other = create(:user, name: "Other Person", username: "othertwo")
      both = User.where(id: [zola, other])

      expect(both.matching_picker_text("zola", create(:user, :staff))).to contain_exactly(zola)
      expect(both.matching_picker_text("zola", create(:user, :regular_user))).to be_empty
      expect(both.matching_picker_text("miles", create(:user, :regular_user))).to contain_exactly(zola)
      expect(both.matching_picker_text(" ", create(:user, :staff))).to contain_exactly(zola, other)
    end
  end

  describe ".picker_search" do
    let!(:target) { create(:user, name: "Émile Zola", username: "emilez") }
    let!(:other) { create(:user, name: "Someone Else", username: "someoneelse") }
    let(:staff_viewer) { build(:user, :staff) }
    let(:regular_viewer) { build(:user, :regular_user) }

    it "gives staff a part-of-text match on name or username, ignoring accents and case" do
      expect(User.picker_search("emile", staff_viewer)).to contain_exactly(target)
      expect(User.picker_search("MILEZ", staff_viewer)).to contain_exactly(target)
      expect(User.picker_search("zola", staff_viewer)).to contain_exactly(target)
      expect(User.picker_search("zzz", staff_viewer)).to be_empty
    end

    it "gives everyone else a match on username only" do
      expect(User.picker_search("milez", regular_viewer)).to contain_exactly(target)
      expect(User.picker_search("zola", regular_viewer)).to be_empty
    end

    it "lists the matches by name ignoring case, then by id" do
      first = create(:user, name: "zora match", username: "zoramatch1")
      second = create(:user, name: "Zora Match", username: "zoramatch2")
      early = create(:user, name: "Aaron Zora", username: "aaronzora")
      found = User.picker_search("zora", staff_viewer).where(id: [first, second, early])
      expect(found.to_a).to eq([early, first, second])
    end

    it "never searches email" do
      create(:user, name: "Mailbox Holder", username: "mailboxholder", email: "needle.address@example.com")
      expect(User.picker_search("needle", staff_viewer)).to be_empty
    end

    it "matches nothing for a blank term or one shorter than two characters, and strips the term" do
      expect(User.picker_search(nil, staff_viewer)).to be_empty
      expect(User.picker_search("   ", staff_viewer)).to be_empty
      expect(User.picker_search(" e ", staff_viewer)).to be_empty
      expect(User.picker_search(" em ", staff_viewer)).to contain_exactly(target)
    end

    it "matches % and _ as themselves" do
      expect(User.picker_search("%%", staff_viewer)).to be_empty
      expect(User.picker_search("emil_z", staff_viewer)).to be_empty
    end

    it "lists at most 10 users, by name then id" do
      create_list(:user, 12, name: "Capped Person")
      found = User.picker_search("capped person", staff_viewer).to_a
      expect(found.size).to eq(10)
      expect(found).to eq(found.sort_by { |user| [user.name, user.id] })
    end

    it "leaves out soft-deleted users" do
      gone = create(:user, name: "Émile Gone", username: "emilegone", deleted: true)
      expect(User.picker_search("emilegone", staff_viewer)).not_to include(gone)
    end

    # Pickers narrow who can be offered with a scope that may join tables with their own name column.
    it "searches the user's own name and username when the scope joins a table that also has a name" do
      create(:space, name: "Zola Room")
      target.update!(space_id: Space.find_by!(name: "Zola Room").id)
      expect(User.joins(:space).picker_search("emile", staff_viewer)).to contain_exactly(target)
      expect(User.joins(:space).picker_search("zola", staff_viewer)).to contain_exactly(target)
      expect(User.joins(:space).picker_search("milez", regular_viewer)).to contain_exactly(target)
    end
  end

  describe "avatar helpers" do
    it "display_avatar falls back to the default path; has_avatar? reflects attachment" do
      u = create(:user, :regular_user)
      expect(u.display_avatar).to eq("/default-avatar.png")
      expect(u.has_avatar?).to be(false)
    end
  end

  describe "department and identity_readable" do
    it "department is nil without a program", mutant_expression: ["User", "User#department"] do
      expect(build(:user, program: nil).department).to be_nil
    end

    it "department looks up the UniProgram, trimming ' in'", mutant_expression: ["User", "User#department"] do
      UniProgram.create!(program: "Software Engineering", department: "EECS", faculty: "Engineering", level: "undergrad")
      # gsub(' in','') removes only the word " in" from the user's program string and tries the result as an alternative
      UniProgram.create!(program: "BASc Software Engineering", department: "EECS2", faculty: "Engineering", level: "undergrad")
      expect(build(:user, program: "Software Engineering").department).to eq("EECS")
      expect(build(:user, program: "BASc in Software Engineering").department).to eq("EECS2")
      expect(build(:user, program: "Unknown Thing").department).to be_nil
    end

    it "department takes the active program first, then the department first by name",
       mutant_expression: ["User", "User#department"] do
      rows = [["Alpha", "Bachelor", false], ["Zoology", "Doctorate", true], ["Mechanics", "Master's", true]]
      rows.each do |department, level, active|
        create(:uni_program, program: "Shared", department: department, level: level, active: active)
      end

      expect(build(:user, program: "Shared").department).to eq("Mechanics")
    end

    it "department finds a program listed with ' in' under its own name",
       mutant_expression: ["User", "User#department"] do
      UniProgram.create!(program: "BSc in Physics", department: "PHY", faculty: "Science", level: "undergrad")

      expect(build(:user, program: "BSc in Physics").department).to eq("PHY")
    end

    describe "#identity_readable" do
      def readable(identity, year = nil, locale: :en)
        I18n.with_locale(locale) { build(:user, identity: identity, year_of_study: year).identity_readable }
      end

      it "names a non-student's identity" do
        expect(readable("community_member")).to eq("Community Member")
        expect(readable("faculty_member")).to eq("Faculty Member")
        expect(readable("staff_member")).to eq("Staff Member")
        expect(readable("community_member", locale: :fr)).to eq("Membre de la communauté")
        expect(readable("staff_member", locale: :fr)).to eq("Membre du personnel")
      end

      it "words a student's year and identity in English" do
        expect(readable("undergrad", 1)).to eq("1st Year Undergraduate")
        expect(readable("undergrad", 2)).to eq("2nd Year Undergraduate")
        expect(readable("grad", 3)).to eq("3rd Year Graduate")
        expect(readable("international_undergrad", 4)).to eq("4th Year International Undergraduate")
        expect(readable("international_grad", 11)).to eq("11th Year International Graduate")
      end

      it "words a student's year and identity in French, with 1re but 2e" do
        expect(readable("undergrad", 1, locale: :fr)).to eq("Étudiant de premier cycle, 1re année")
        expect(readable("undergrad", 2, locale: :fr)).to eq("Étudiant de premier cycle, 2e année")
        expect(readable("grad", 3, locale: :fr)).to eq("Étudiant aux cycles supérieurs, 3e année")
        expect(readable("international_undergrad", 4, locale: :fr)).to eq("Étudiant international de premier cycle, 4e année")
        expect(readable("international_grad", 5, locale: :fr)).to eq("Étudiant international aux cycles supérieurs, 5e année")
      end

      it "returns a string for a blank identity, in both languages" do
        [nil, ""].each do |blank|
          expect(readable(blank)).to eq("")
          expect(readable(blank, 2, locale: :fr)).to eq("")
        end
      end

      it "gives a student without a usable year of study just the identity" do
        [nil, 0].each do |year|
          expect(readable("undergrad", year)).to eq("Undergraduate")
          expect(readable("grad", year, locale: :fr)).to eq("Étudiant aux cycles supérieurs")
        end
      end

      it "mixes no language: no English word appears in a French result and no French word in an English one" do
        User::IDENTITIES.each do |identity|
          year = User::STUDENT_IDENTITIES.include?(identity) ? 2 : nil
          expect(readable(identity, year, locale: :fr)).not_to match(/\b(year|undergraduate|graduate|member|unknown)\b/i)
          expect(readable(identity, year)).not_to match(/\b(année|étudiant|membre|inconnu)\b/i)
        end
      end
    end
  end

  describe "membership helpers" do
    it "has_active_membership? follows paid, unexpired memberships" do
      u = create(:user, :regular_user)
      expect(u.has_active_membership?).to be(false)
      create(:membership, user: u, status: "paid", end_date: 1.week.from_now)
      expect(u.has_active_membership?).to be(true)
    end

    it "an expired or revoked membership does not count" do
      u = create(:user, :regular_user)
      create(:membership, user: u, status: "paid", end_date: 1.day.ago)
      create(:membership, user: u, status: "revoked", end_date: 1.week.from_now)
      expect(u.has_active_membership?).to be(false)
    end
  end

  describe "#printer_sessions_in_use" do
    it "lists only this user's sessions still in use, oldest first, with their printer names" do
      u = create(:user, :regular_user)
      create(:printer_session, user: u, printer: create(:printer, :UM2P_02), in_use: true)
      create(:printer_session, user: u, printer: create(:printer, :UM3_01), in_use: false)
      create(:printer_session, printer: create(:printer, :RPL2_02), in_use: true)
      create(:printer_session, user: u, printer: create(:printer, :RPL2_01), in_use: true)

      expect(u.printer_sessions_in_use.map { |session| session.printer.name }).to eq(["UM2P - 02", "RPL2 - 01"])
    end
  end

  describe "#lock_account! / #record_failed_attempt! (never shorten a lock)" do
    let(:u) { create(:user, :regular_user) }

    it "locks for LOCK_DURATION and mails the unlock link" do
      freeze_time
      expect { u.lock_account! }.to have_enqueued_mail(MsrMailer, :unlock_account)
      expect { perform_enqueued_jobs }.to change { ActionMailer::Base.deliveries.size }.by(1)
      expect(u.reload.locked).to be(true)
      expect(u.locked_until).to eq(User::LOCK_DURATION.from_now)
    end

    it "is a no-op, with no second mail, for an account already locked for longer (admin lock)" do
      admin_until = 99.years.from_now
      u.update_columns(locked: true, locked_until: admin_until)
      expect { u.lock_account! }.not_to have_enqueued_mail(MsrMailer, :unlock_account)
      expect(u.reload.locked_until).to be_within(1.second).of(admin_until)
    end

    it "is a no-op for a permanent lock (locked_until nil)" do
      u.update_columns(locked: true, locked_until: nil)
      expect { u.lock_account! }.not_to(change { ActionMailer::Base.deliveries.size })
      expect(u.reload.locked_until).to be_nil
    end

    it "failed attempts past the threshold leave an admin lock alone" do
      u.update_columns(locked: true, locked_until: 99.years.from_now, auth_attempts: 5)
      expect { u.record_failed_attempt! }.not_to(change { u.reload.locked_until })
    end

    it "locks an unlocked account and mails a working unlock link to its address" do
      freeze_time
      u.lock_account!
      perform_enqueued_jobs
      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to eq([u.email])
      expect(User.unlock_link_valid?(u.generate_token_for(:account_unlock))).to be(true)
      expect(mail.body.encoded).to include(CGI.escape(u.generate_token_for(:account_unlock)))
    end

    it "is a no-op when the lock already ends at the moment a new lock would" do
      freeze_time
      u.update!(locked: true, locked_until: User::LOCK_DURATION.from_now)
      expect { u.lock_account! }.not_to have_enqueued_mail(MsrMailer, :unlock_account)
      expect(u.reload.locked_until).to eq(User::LOCK_DURATION.from_now)
    end

    it "extends a shorter lock still in effect and mails again" do
      freeze_time
      u.update!(locked: true, locked_until: 1.minute.from_now)
      expect { u.lock_account! }.to have_enqueued_mail(MsrMailer, :unlock_account)
      expect(u.reload.locked_until).to eq(User::LOCK_DURATION.from_now)
    end

    it "locks again when the earlier lock has lapsed" do
      freeze_time
      u.update!(locked: true, locked_until: 1.minute.ago)
      expect { u.lock_account! }.to have_enqueued_mail(MsrMailer, :unlock_account)
      expect(u.reload.locked_until).to eq(User::LOCK_DURATION.from_now)
    end

    it "locks an account that is not flagged locked even when a later locked_until is stored" do
      freeze_time
      u.update!(locked: false, locked_until: 99.years.from_now)
      expect { u.lock_account! }.to have_enqueued_mail(MsrMailer, :unlock_account)
      expect(u.reload).to have_attributes(locked: true, locked_until: User::LOCK_DURATION.from_now)
    end
  end

  describe "#apply_email_change",
    mutant_expression: ["User#apply_email_change", "User#apply_claimed_email_change"] do
    let(:u) { create(:user, :regular_user, email: "old.address@example.com") }
    let(:new_email) { "fresh.address@example.com" }
    let!(:token) { u.generate_email_change_token(new_email) }

    def stored(account) = User.where(id: account.id).pick(:email)

    it "changes the address, and keeps the one it replaced for the caller" do
      expect(u.apply_email_change(token)).to eq(:changed)
      expect(stored(u)).to eq(new_email)
      expect(u.email_previously_was).to eq("old.address@example.com")
    end

    it "changes it once when the copy it was asked on is stale" do
      stale = User.find(u.id)
      u.apply_email_change(token)

      expect(stale.apply_email_change(token)).to eq(:already_changed)
      expect(stored(u)).to eq(new_email)
    end

    it "is stale once the account's sessions were ended since the copy was loaded" do
      loaded = User.find(u.id)
      User.where(id: u.id).update_all(token_version: u.token_version + 1)

      expect(loaded.apply_email_change(token)).to eq(:stale)
      expect(stored(u)).to eq("old.address@example.com")
    end

    it "is stale once the address became another one since the copy was loaded" do
      loaded = User.find(u.id)
      User.where(id: u.id).update_all(email: "moved.elsewhere@example.com")

      expect(loaded.apply_email_change(token)).to eq(:stale)
      expect(stored(u)).to eq("moved.elsewhere@example.com")
    end

    it "is stale for another account, a changed token and an expired one" do
      other = create(:user, :regular_user)
      expect(other.apply_email_change(token)).to eq(:stale)
      expect(u.apply_email_change("#{token}x")).to eq(:stale)
      travel 25.hours
      expect(u.apply_email_change(token)).to eq(:stale)
      expect(stored(u)).to eq("old.address@example.com")
    end

    it "is refused when another account took the address" do
      create(:user, :regular_user, email: new_email)

      expect(u.apply_email_change(token)).to eq(:refused)
      expect(stored(u)).to eq("old.address@example.com")
    end

    it "is refused, with the reason, when the address is not valid" do
      expect(u.apply_email_change(u.generate_email_change_token("not-an-address"))).to eq(:refused)
      expect(u.errors[:email]).not_to be_empty
      expect(stored(u)).to eq("old.address@example.com")
    end
  end

  describe "#generate_email_change_token",
    mutant_expression: ["User.email_change_from_token", "User.email_change_claim",
                        "User#generate_email_change_token"] do
    let(:u) { create(:user, :regular_user) }
    let(:new_email) { "fresh.address@example.com" }

    it "reads nothing from a value that is not a signed token" do
      expect([nil, "", ["x"], { "a" => "b" }].map { |value| User.email_change_claim(value) }).to all(be_nil)
    end

    it "resolves to the user and the new address" do
      expect(User.email_change_from_token(u.generate_email_change_token(new_email))).to eq([u, new_email])
    end

    it "resolves to the user it was issued for, not another one" do
      other = create(:user, :regular_user)
      expect(User.email_change_from_token(other.generate_email_change_token(new_email))).to eq([other, new_email])
    end

    it "carries the address it was issued for" do
      expect(User.email_change_from_token(u.generate_email_change_token("a@example.com")).last).to eq("a@example.com")
      expect(User.email_change_from_token(u.generate_email_change_token("b@example.com")).last).to eq("b@example.com")
    end

    it "is valid just before 24 hours and dead from 24 hours on" do
      freeze_time
      token = u.generate_email_change_token(new_email)
      travel_to(24.hours.from_now - 1.second) { expect(User.email_change_from_token(token)).to eq([u, new_email]) }
      travel_to(24.hours.from_now + 1.second) { expect(User.email_change_from_token(token)).to be_nil }
    end

    it "stops resolving once the account's address changes" do
      token = u.generate_email_change_token(new_email)
      u.update!(email: "moved.elsewhere@example.com")
      expect(User.email_change_from_token(token)).to be_nil
    end

    it "stops resolving once the account's sessions are ended" do
      token = u.generate_email_change_token(new_email)
      u.update!(token_version: u.token_version + 1)
      expect(User.email_change_from_token(token)).to be_nil
    end

    it "still resolves after an unrelated change to another user's session version" do
      token = u.generate_email_change_token(new_email)
      create(:user, :regular_user).update!(token_version: 7)
      expect(User.email_change_from_token(token)).to eq([u, new_email])
    end

    it "is not accepted by another purpose's verifier" do
      token = u.generate_email_change_token(new_email)
      expect(Rails.application.message_verifier(:email_change).verified(token, purpose: :other)).to be_nil
    end
  end

  describe "#timed_lockout? (one-day threshold, matching the migration backfill)" do
    let(:u) { create(:user, :regular_user) }

    it "is true for a brute-force lock, a lapsed lock and a lock ending within a day" do
      [5.minutes.from_now, 1.minute.ago, 20.hours.from_now].each do |until_time|
        u.update_columns(locked: true, locked_until: until_time)
        expect(u.reload.timed_lockout?).to be(true), until_time.to_s
      end
    end

    it "is false for an admin lock (99 years, two days, or no end) and for an unlocked user" do
      [99.years.from_now, 2.days.from_now, nil].each do |until_time|
        u.update_columns(locked: true, locked_until: until_time)
        expect(u.reload.timed_lockout?).to be(false), until_time.to_s
      end
      u.update_columns(locked: false, locked_until: nil)
      expect(u.reload.timed_lockout?).to be(false)
    end
  end

  describe "#reload and the memoized pword" do
    it "drops an unsaved password change, so authenticate_password follows the stored hash again" do
      u = create(:user, :regular_user)
      u.pword = "SomethingElse1!x"
      expect(u.authenticate_password("SomethingElse1!x")).to be(true)
      u.reload
      expect(u.authenticate_password("SomethingElse1!x")).to be(false)
      expect(u.authenticate_password("asa32A353#")).to be(true)
      expect(u.token_version).to eq(0)
    end
  end

  describe "a stored bcrypt hash that contains a word of the username" do
    # The strength validator used to run against the stored hash on every update,
    # so unrelated saves (the brute-force lock, counters, profile edits) failed
    # silently for such users.
    let(:forced) { "$2a$12$" + ("a" * 22) + "hunterxsmith" + ("b" * 19) }
    let(:u) { create(:user, :regular_user, username: "hunterxsmith").tap { |x| x.update_columns(password: forced) } }

    it "still locks the account after MAX_AUTH_ATTEMPTS failed attempts" do
      User::MAX_AUTH_ATTEMPTS.times { u.reload.record_failed_attempt! }
      u.reload
      expect(u.locked).to be(true)
      expect(u.locked_until).to be_present
    end

    it "locks a legacy-invalid row (old username, stale gender) after MAX_AUTH_ATTEMPTS failures" do
      # the lock was written with a validated update that silently failed for such rows
      legacy = create(:user, :regular_user)
      legacy.update_columns(username: "old_user_name_longer_than_20", gender: "stale value")
      expect(legacy.reload).not_to be_valid
      User::MAX_AUTH_ATTEMPTS.times { legacy.reload.record_failed_attempt! }
      expect(legacy.reload.locked).to be(true)
      legacy.reset_auth_attempts!
      expect(legacy.reload.auth_attempts).to eq(0)
    end

    it "persists reset_auth_attempts!, last_signed_in_time and an ordinary profile update" do
      u.update_columns(auth_attempts: 3)
      u.reset_auth_attempts!
      expect(u.reload.auth_attempts).to eq(0)
      expect(u.update(last_signed_in_time: Time.current, name: "New Name")).to be(true)
      expect(u.reload.name).to eq("New Name")
    end

    it "does not validate a stored hash, but still validates a plaintext password" do
      expect(u.plaintext_password_changing?).to be(false)
      u.password = "hunterxsmith1A!"
      expect(u.plaintext_password_changing?).to be(true)
      expect(u).not_to be_valid
      expect(u.errors[:password]).to be_present
    end

    it "a bcrypt-SHAPED plaintext is still checked for strength; only the hash pword= made is skipped" do
      shaped = "$2a$10$" + ("a" * 22) + "hunterxsmith" + ("b" * 19)
      typed = build(:user, :regular_user, username: "hunterxsmith")
      typed.password = shaped
      typed.password_confirmation = shaped
      expect(typed).not_to be_valid
      expect(typed.errors[:password]).to be_present

      own = build(:user, :regular_user, username: "hunterxsmith")
      allow(BCrypt::Password).to receive(:create).and_return(BCrypt::Password.new(shaped))
      own.pword = "Xk3#vbN9!qLw"
      own.valid?
      expect(own.errors[:password]).to be_empty
    end

    it "plaintext_password_problems reports weak passwords and runs no other validation" do
      expect(u.plaintext_password_problems("abc")).not_to be_empty
      expect(u.plaintext_password_problems("")).not_to be_empty
      expect(u.plaintext_password_problems("hunterxsmith1A!")).not_to be_empty
      expect(u.plaintext_password_problems("Xk3#vbN9!qLw")).to be_empty
    end
  end

  describe "destroying a user", mutant_expression: "User#refuse_destroy" do
    let(:user) { create(:user, :regular_user) }
    let(:refusal) { "An account is never destroyed, so that its history is kept. Hide it with soft_delete! instead." }

    it "is always refused, saying to hide the account with soft_delete!" do
      expect(user.destroy).to be(false)
      expect(user.errors.full_messages).to eq([refusal])
      expect { user.destroy! }.to raise_error(ActiveRecord::RecordNotDestroyed)
      expect(described_class.unscoped.exists?(user.id)).to be(true)
    end

    it "says so in French" do
      message = I18n.with_locale(:fr) { user.destroy || user.errors.full_messages.join }

      expect(message).to include("soft_delete!").and include("jamais")
    end

    it "takes nothing the account holds with it" do
      history = [create(:job_order, user: user), create(:membership, user: user),
                 create(:coupon_code, :claimed, user: user),
                 create(:key_transaction, user: user), create(:repository, owner: user, users: [user]),
                 Order.create!(user: user), CcMoney.create!(user: user, cc: 10)]

      expect(user.destroy).to be(false)
      history.each { |row| expect(row.class.exists?(row.id)).to be(true), row.class.name }
      expect(history[4].users.reload).to eq([user])
    end

    it "is refused for an account holding a card, which stays linked" do
      card = create(:rfid, user: user)

      expect(user.destroy).to be(false)
      expect(user.errors.full_messages).to eq([refusal])
      expect(card.reload.user_id).to eq(user.id)
    end
  end

  describe "#save_unless_email_taken" do
    it "answers nil and saves nothing when the email was taken between validation and the insert" do
      existing = create(:user)
      newcomer = build(:user, email: existing.email)
      allow(newcomer).to receive(:valid?).and_return(true)

      expect { expect(newcomer.save_unless_email_taken).to be_nil }.not_to change(User.unscoped, :count)
    end

    it "re-raises a unique violation that is not about the email and creates no account" do
      existing = create(:user)
      newcomer = build(:user, username: existing.username.upcase)
      allow(newcomer).to receive(:valid?).and_return(true)

      expect { newcomer.save_unless_email_taken }.to raise_error(ActiveRecord::RecordNotUnique, /username/)
      expect(User.unscoped.where("lower(username) = ?", existing.username.downcase).count).to eq(1)
      expect(newcomer).not_to be_persisted
    end
  end

  describe ".find_by_username" do
    let!(:user) { create(:user, :regular_user, username: "LaserFan") }

    it "finds the user whatever the case of the name" do
      expect(User.find_by_username("laserfan")).to eq(user)
      expect(User.find_by_username("LASERFAN")).to eq(user)
    end

    it "finds nobody for a missing or empty name" do
      expect(User.find_by_username(nil)).to be_nil
      expect(User.find_by_username("")).to be_nil
    end
  end

  describe ".email_shape_error" do
    it "names the problem for a malformed address, in the current locale" do
      expect(User.email_shape_error("not-an-address")).to be_present
      expect(I18n.with_locale(:fr) { User.email_shape_error("not-an-address") }).not_to include("translation missing")
    end

    it "accepts a well-formed address and does not apply the provider-typo hint" do
      expect(User.email_shape_error("someone@example.com")).to be_nil
      expect(User.email_shape_error("someone@gmial.com")).to be_nil
    end
  end

  describe ".identity_label" do
    it "humanizes the stored identity, keeps a blank one blank and shows a missing one as None" do
      expect(User.identity_label("community_member")).to eq("Community member")
      expect(User.identity_label("")).to eq("")
      expect(User.identity_label(nil)).to eq("None")
    end
  end

  describe ".faculty_label" do
    it "shows Génie as Engineering and a blank faculty as None, and every other value as stored" do
      expect(User.faculty_label("Génie")).to eq("Engineering")
      expect(User.faculty_label("Éducation")).to eq("Éducation")
      expect(User.faculty_label("Education")).to eq("Education")
      expect(User.faculty_label("Unlisted")).to eq("Unlisted")
      expect(User.faculty_label("")).to eq("None")
      expect(User.faculty_label(nil)).to be_nil
    end
  end

  describe "private profile section audiences" do
    let(:owner) { create(:user, :regular_user) }
    let(:other) { create(:user, :regular_user) }
    let(:staff) { create(:user, :staff) }
    let(:admin) { create(:user, :admin) }
    let(:guest) { User.new }

    it "shows keys to staff and admins only" do
      expect([guest, other, owner].map { |v| owner.keys_visible_to?(v) }).to all(be(false))
      expect([staff, admin].map { |v| owner.keys_visible_to?(v) }).to all(be(true))
    end

    it "shows lockers to the owner, staff and admins" do
      expect([guest, other].map { |v| owner.lockers_visible_to?(v) }).to all(be(false))
      expect([owner, staff, admin].map { |v| owner.lockers_visible_to?(v) }).to all(be(true))
    end

    it "shows certifications to the owner, staff and admins" do
      expect([guest, other].map { |v| owner.certifications_visible_to?(v) }).to all(be(false))
      expect([owner, staff, admin].map { |v| owner.certifications_visible_to?(v) }).to all(be(true))
    end

    it "shows the CC balance to the owner, staff and admins" do
      expect([guest, other].map { |v| owner.cc_balance_visible_to?(v) }).to all(be(false))
      expect([owner, staff, admin].map { |v| owner.cc_balance_visible_to?(v) }).to all(be(true))
    end

    it "shows roles to admins only" do
      expect([guest, other, owner, staff].map { |v| owner.roles_visible_to?(v) }).to all(be(false))
      expect(owner.roles_visible_to?(admin)).to be(true)
    end

    it "shows key certifications to admins, and to staff or teams members on their own profile" do
      expect([guest, other, owner, staff].map { |v| owner.key_certification_visible_to?(v) }).to all(be(false))
      expect(owner.key_certification_visible_to?(admin)).to be(true)
      expect(staff.key_certification_visible_to?(staff)).to be(true)
      owner.programs.create!(program_type: Program::TEAMS)
      expect(owner.key_certification_visible_to?(owner)).to be(true)
      expect(owner.key_certification_visible_to?(other)).to be(false)
    end

    it "shows the profile JSON to the owner, staff and admins" do
      expect([guest, other].map { |v| owner.profile_json_visible_to?(v) }).to all(be(false))
      expect([owner, staff, admin].map { |v| owner.profile_json_visible_to?(v) }).to all(be(true))
    end
  end

  describe "#ensure_key_certification" do
    it "makes one empty key certification for staff and Teams members, and none for others" do
      staff = create(:user, :staff)
      teams = create(:user, :regular_user).tap { |u| u.programs.create!(program_type: Program::TEAMS) }
      regular = create(:user, :regular_user)
      [staff, teams, regular].each(&:ensure_key_certification)
      staff.reload.ensure_key_certification
      expect(KeyCertification.where(user_id: [staff.id, teams.id, regular.id]).group(:user_id).count)
        .to eq(staff.id => 1, teams.id => 1)
    end

    it "keeps the key certification a staff member already has, with its stored values" do
      staff = create(:user, :staff)
      existing = KeyCertification.create!(user: staff)

      expect { staff.reload.ensure_key_certification }.not_to(change { KeyCertification.pluck(:id, :user_id) })
      expect(staff.reload.key_certification).to eq(existing)
    end
  end

  describe "progress in a training" do
    let(:user) { create(:user, :regular_user) }
    let(:training) { create(:training) }

    def certify(level, session_level: level, training: self.training)
      session = create(:training_session, training: training, level: session_level)
      create(:certification, user: user, training: training, training_session: session, level: level)
    end

    it "is nothing for a training the user has not started" do
      expect(user.certified_level(training.id)).to be_nil
      expect(user.training_standing(training.id)).to be_nil
      expect(user.recommended_levels(training.id)).to eq(%w[Beginner])
      expect(user.highest_badge(training)).to be_nil
    end

    it "is Newbie once a learning module of the training is completed or one of its projects awarded" do
      create(:learning_module_track, :completed, user: user, learning_module: create(:learning_module, training: training))
      other = create(:training)
      create(:order_item, :awarded, proficient_project: create(:proficient_project, training: other), order: create(:order, user: user))
      unfinished = create(:training)
      create(:learning_module_track, user: user, learning_module: create(:learning_module, training: unfinished))

      expect([training, other, unfinished].map { |t| user.training_standing(t.id) }).to eq(["Newbie", "Newbie", nil])
    end

    it "is the highest certified level, with the levels counted up to it and the badge from the highest session" do
      certify("Beginner")
      intermediate = certify("Intermediate")
      other = create(:training)
      certify("Beginner", training: other)

      expect(user.certified_level(training.id)).to eq("Intermediate")
      expect(user.training_standing(training.id)).to eq("Intermediate")
      expect(user.recommended_levels(training.id)).to eq(%w[Beginner Intermediate])
      expect(user.highest_badge(training)).to eq(intermediate)
      expect(user.recommended_levels(other.id)).to eq(%w[Beginner])
      expect(user.recommended_levels(create(:training).id)).to eq(%w[Beginner])
    end

    it "counts Advanced as all three levels" do
      certify("Advanced")

      expect(user.recommended_levels(training.id)).to eq(%w[Beginner Intermediate Advanced])
    end

    it "takes the badge from the session level while the standing comes from the certification level" do
      from_beginner_session = certify("Advanced", session_level: "Beginner")
      from_advanced_session = certify("Beginner", session_level: "Advanced")

      expect(user.certified_level(training.id)).to eq("Advanced")
      expect(user.highest_badge(training)).to eq(from_advanced_session)
      expect(user.highest_badge(training)).not_to eq(from_beginner_session)
    end

    it "reflects a certification added after the progress was read once reload is called" do
      expect(user.training_standing(training.id)).to be_nil
      expect(user.highest_badge(training)).to be_nil
      expect(user.recommended_levels(training.id)).to eq(%w[Beginner])
      cert = certify("Advanced")

      expect(user.training_standing(training.id)).to be_nil
      user.reload

      expect(user.training_standing(training.id)).to eq("Advanced")
      expect(user.highest_badge(training)).to eq(cert)
      expect(user.recommended_levels(training.id)).to eq(%w[Beginner Intermediate Advanced])
      expect(user.held_training_levels).to eq(Set[[training.id, "Advanced"]])
    end

    it "leaves out a deactivated certification" do
      certify("Advanced").update!(active: false)

      expect(user.training_standing(training.id)).to be_nil
      expect(user.highest_badge(training)).to be_nil
    end
  end

  describe "#staff_app_session_json" do
    it "holds the id, username and role, and nothing else" do
      user = create(:user, :regular_user)

      expect(user.staff_app_session_json).to eq("id" => user.id, "username" => user.username, "role" => user.role)
    end

    it "leaves out the password, access token, wallet, student number and the year bookkeeping" do
      user = create(:user, :student, access_token: "secret-token", student_id: "300123456")

      expect(user.staff_app_session_json.keys).to eq(%w[id username role])
    end
  end

  describe "#staff_app_profile_json" do
    let(:keys) { %w[id username name email faculty program year_of_study identity role] }

    it "holds the profile fields with the year of study as it stands today, and no rfid without a card" do
      travel_to(Time.zone.local(2024, 9, 5)) do
        @user = create(:user, :student, identity: "undergrad", year_of_study: "2",
                                        created_at: Time.zone.local(2024, 3, 10, 12))
      end

      travel_to(Time.zone.local(2026, 3, 1, 12)) do
        expect(@user.staff_app_profile_json).to eq(
          "id" => @user.id, "username" => @user.username, "name" => @user.name, "email" => @user.email,
          "faculty" => @user.faculty, "program" => @user.program, "year_of_study" => "4",
          "identity" => "undergrad", "role" => @user.role
        )
      end
    end

    it "adds only the card number of a linked card" do
      user = create(:user, :regular_user)
      Rfid.create!(card_number: "abc123", user: user)

      json = user.reload.staff_app_profile_json

      expect(json.keys).to match_array(keys + ["rfid"])
      expect(json["rfid"]).to eq("card_number" => "abc123")
    end

    it "leaves out the password, access token, wallet and student number" do
      user = create(:user, :student, access_token: "secret-token", student_id: "300123456")

      expect(user.staff_app_profile_json.keys).to match_array(keys)
    end
  end

  describe "#calendar_spaces and #calendar_space" do
    let(:user) { create(:user, :staff) }
    let!(:first_space) { create(:space) }
    let!(:second_space) { create(:space) }
    let!(:unstaffed_space) { create(:space) }

    it "are empty and nil for a user staffed in no space, whatever their saved space" do
      user.update!(space_id: first_space.id)
      expect(user.calendar_spaces).to be_empty
      expect(user.calendar_space).to be_nil
    end

    context "with the user staffed in two spaces" do
      before do
        create(:staff_space, user: user, space: second_space)
        create(:staff_space, user: user, space: first_space)
      end

      it "lists only the spaces they are staffed in" do
        expect(user.calendar_spaces).to match_array([first_space, second_space])
      end

      it "is the saved space when they are staffed in it" do
        user.update!(space_id: second_space.id)
        expect(user.calendar_space).to eq(second_space)
      end

      it "is the lowest-id staffed space when they have no saved space" do
        user.update!(space_id: nil)
        expect(user.calendar_space).to eq(first_space)
      end

      it "is the lowest-id staffed space when the saved space is one they are not staffed in" do
        user.update!(space_id: unstaffed_space.id)
        expect(user.calendar_space).to eq(first_space)
      end
    end
  end
end

RSpec.describe User, "#rehash_password!" do
  let(:user) { create(:user) }

  around do |example|
    original = BCrypt::Engine.cost
    BCrypt::Engine.cost = 5
    example.run
  ensure
    BCrypt::Engine.cost = original
  end

  it "stores the password again at the current cost and returns true" do
    expect(user.rehash_password!("asa32A353#")).to be(true)
    expect(BCrypt::Password.new(user.reload.password).cost).to eq(5)
    expect(user.authenticate_password("asa32A353#")).to be(true)
  end

  it "writes nothing and returns false when the stored password changed after this instance was loaded" do
    stale = User.find(user.id)
    stale.password
    User.find(user.id).store_new_password!("Newer-pass-77!")
    newer_hash = user.reload.password

    expect(stale.rehash_password!("asa32A353#")).to be(false)
    expect(user.reload.password).to eq(newer_hash)
    expect(BCrypt::Password.new(newer_hash)).to eq("Newer-pass-77!")
    expect(BCrypt::Password.new(newer_hash)).not_to eq("asa32A353#")
  end

  it "returns false for a hash already at the current cost" do
    BCrypt::Engine.cost = 4
    expect(user.rehash_password!("asa32A353#")).to be(false)
  end

  it "leaves the instance holding the stored hash, with no unsaved change and the new cost" do
    expect(user.password_hash_outdated?).to be(true)
    stored_before = user.password

    expect(user.rehash_password!("asa32A353#")).to be(true)

    stored_now = User.where(id: user.id).pick(:password)
    expect(stored_now).not_to eq(stored_before)
    expect(user.password).to eq(stored_now)
    expect(user.password.class).to eq(String)
    expect(user.changed?).to be(false)
    expect(user.password_changed?).to be(false)
    expect(user.pword.cost).to eq(5)
    expect(user.pword.to_s).to eq(stored_now)
    expect(user.password_hash_outdated?).to be(false)
    expect(user.authenticate_password("asa32A353#")).to be(true)
  end

  it "keeps the other unsaved changes of the instance and does not save them" do
    user.name = "Unsaved Name"

    expect(user.rehash_password!("asa32A353#")).to be(true)

    expect(user.changed).to eq(["name"])
    expect(User.where(id: user.id).pick(:name)).not_to eq("Unsaved Name")
  end

  it "keeps the token version and updates only the password column of the row" do
    version = user.token_version
    other_columns = User.where(id: user.id).pick(:name, :email, :updated_at)

    user.rehash_password!("asa32A353#")

    expect(User.where(id: user.id).pick(:token_version)).to eq(version)
    expect(User.where(id: user.id).pick(:name, :email, :updated_at)).to eq(other_columns)
  end

  it "updates only its own row, even when another row holds the same hash" do
    other = create(:user)
    other.password = user.password
    other.save!(validate: false)

    user.rehash_password!("asa32A353#")

    expect(User.where(id: other.id).pick(:password)).not_to eq(User.where(id: user.id).pick(:password))
    expect(BCrypt::Password.new(User.where(id: other.id).pick(:password)).cost).to eq(4)
  end
end
