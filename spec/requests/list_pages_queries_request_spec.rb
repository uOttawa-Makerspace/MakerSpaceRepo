# frozen_string_literal: true

require "rails_helper"

# List and index pages run the same queries however many rows they show (spec/support/list_page_queries.rb). Each
# page is loaded with a few rows and with more, each row with records of its own, after a warm-up request.
RSpec.describe "List pages queries", :aggregate_failures, type: :request do
  include VolunteerSpecHelpers

  def rows_in(css) = -> { Nokogiri::HTML(response.body).css(css).size }

  describe "the locker inventory" do
    before do
      allow(LockerOption).to receive(:locker_product_info).and_return({ variants: {} })
      sign_in_as(:admin)
    end

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(lockers_path) } }
      let(:add_rows) { ->(count) { count.times { create(:locker_rental, :active) } } }
      let(:rows_shown) { rows_in("tbody tr[data-locker-id]") }
    end
  end

  describe "the expired locker rentals" do
    before { sign_in_as(:admin) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(expired_locker_rentals_path) } }
      let(:add_rows) { ->(count) { count.times { create(:locker_rental, :active, owned_until: 2.days.ago) } } }
      let(:rows_shown) { rows_in("tbody tr") }
    end
  end

  describe "a locker's rental history" do
    before do
      allow(LockerOption).to receive(:locker_product_info).and_return({ variants: {} })
      sign_in_as(:admin)
    end

    let(:locker) { create(:locker) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(locker_path(locker)) } }
      let(:add_rows) do
        ->(count) { count.times { create(:locker_rental, :active, locker: locker, state: :cancelled) } }
      end
      let(:rows_shown) { rows_in(".list-group-item-action") }
    end
  end

  describe "the volunteer list" do
    before { sign_in_as(:staff) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(volunteer_list_volunteers_path) } }
      let(:add_rows) do
        lambda do |count|
          count.times do
            volunteer = create(:user, :volunteer_with_volunteer_program)
            create(:certification, user: volunteer)
            create(:volunteer_task_join, user: volunteer, volunteer_task: create(:volunteer_task))
          end
        end
      end
      let(:rows_shown) { rows_in("tbody tr") }
    end
  end

  describe "the demotions list" do
    before { sign_in_as(:admin) }

    # One certification earned in a session and one earned through a project, each demoted by a staff member of its own.
    def demote_two
      in_session = create(:certification)
      approval = create(:proficient_project_session,
                        certification: Certification.create!(user: create(:user), level: "Beginner"))
      [in_session, approval.certification].each { |record| record.deactivate(create(:user, :staff), "Unsafe") }
    end

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(demotions_admin_certifications_path) } }
      let(:add_rows) { ->(count) { count.times { demote_two } } }
      let(:rows_shown) { rows_in("#table-js-demotions tbody tr") }
    end
  end

  describe "the training session pages" do
    let(:space) { create(:space) }
    let(:trainer) { sign_in_as(:staff).tap { |user| user.update!(space_id: space.id) } }
    let(:record) { create(:training_session, user: trainer, space: space) }

    # A person inside the space with a certificate earned in a session and one earned through a project, each with a
    # training and a trainer of its own.
    def person_inside
      create(:user, :regular_user).tap do |user|
        create(:lab_session, user: user, space: space, sign_in_time: 1.hour.ago, sign_out_time: 1.hour.from_now)
        create(:certification, user: user)
        create(:proficient_project_session, certification: Certification.create!(user: user, level: "Beginner"))
      end
    end

    describe "the new session page" do
      before { trainer }

      it_behaves_like "a list page whose queries do not grow with its rows" do
        let(:load_page) { -> { get(new_staff_training_session_path) } }
        let(:add_rows) { ->(count) { count.times { person_inside } } }
        let(:rows_shown) { rows_in("#staff-users-table td.user-name") }
      end
    end

    describe "the session page" do
      it_behaves_like "a list page whose queries do not grow with its rows" do
        let(:load_page) { -> { get(staff_training_session_path(record)) } }
        # For each row, one person in the session with an exam and one who is inside but not in it.
        let(:add_rows) do
          lambda do |count|
            count.times do
              trainee = person_inside
              record.users << trainee
              create(:exam, user: trainee, training_session: record, status: "failed")
              person_inside
            end
          end
        end
        let(:rows_shown) { rows_in("#training-session-users-table td.user-name, #space-users-table td.user-name") }
      end
    end
  end

  # The rows a page shows, counted by the marker text each row was given (a row shows once however it is laid out,
  # and a page may change the case of a title).
  def marked(prefix) = -> { response.body.scan(/#{Regexp.escape(prefix)} \d+/i).map(&:downcase).uniq.size }

  def number = (@number = @number.to_i + 1)

  describe "the explore and search pages" do
    let(:add_repositories) do
      lambda do |count|
        count.times do
          repository = create(:repository, title: "Marker Repo #{number}", owner: create(:user, :regular_user))
          Category.create!(repository_id: repository.id, name: "Wearable")
        end
      end
    end

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(explore_path) } }
      let(:add_rows) { add_repositories }
      let(:rows_shown) { marked("Marker Repo") }
    end

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(search_path(q: "Marker Repo")) } }
      let(:add_rows) { add_repositories }
      let(:rows_shown) { marked("Marker Repo") }
    end
  end

  describe "the admin user list and its search" do
    before { sign_in_as(:admin) }

    let(:add_users) do
      lambda do |count|
        count.times do
          user = create(:user, :regular_user, name: "Marker User #{number}")
          create(:lab_session, user: user)
        end
      end
    end

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(admin_users_path) } }
      let(:add_rows) { add_users }
      let(:rows_shown) { marked("Marker User") }
    end

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(search_admin_users_path(q: "Marker User")) } }
      let(:add_rows) { add_users }
      let(:rows_shown) { marked("Marker User") }
    end
  end

  describe "the staff member's training sessions" do
    let!(:staff) { sign_in_as(:staff) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(staff_training_sessions_path) } }
      let(:add_rows) do
        lambda do |count|
          count.times do
            session = create(:training_session, user: staff, 
training: create(:training, name_en: "Marker Training #{number}"))
            create(:certification, training_session: session, training: session.training, 
user: create(:user, :regular_user))
          end
        end
      end
      let(:rows_shown) { marked("Marker Training") }
    end
  end

  describe "training sessions with deleted trainees" do
    let(:space) { create(:space) }

    def session_with_deleted_trainee(instructor)
      create(:training_session, user: instructor, space: space,
                                training: create(:training, name_en: "Marker Training #{number}")).tap do |session|
        session.users << [create(:user, :regular_user), create(:user, :regular_user, deleted: true)]
      end
    end

    context "on the staff member's list" do
      let!(:staff) { sign_in_as(:staff) }

      it_behaves_like "a list page whose queries do not grow with its rows" do
        let(:load_page) { -> { get(staff_training_sessions_path) } }
        let(:add_rows) { ->(count) { count.times { session_with_deleted_trainee(staff) } } }
        let(:rows_shown) { marked("Marker Training") }
      end
    end

    context "on the admin list" do
      let!(:admin) { sign_in_as(:admin) }

      it_behaves_like "a list page whose queries do not grow with its rows" do
        let(:load_page) { -> { get(admin_training_sessions_path) } }
        let(:add_rows) { ->(count) { count.times { session_with_deleted_trainee(admin) } } }
        let(:rows_shown) { rows_in("tbody .clickable-username") }
      end
    end

    context "on the session page" do
      let(:trainer) { sign_in_as(:staff) }
      let(:record) { create(:training_session, user: trainer, space: space) }

      it_behaves_like "a list page whose queries do not grow with its rows" do
        let(:load_page) { -> { get(staff_training_session_path(record)) } }
        let(:add_rows) do
          lambda do |count|
            count.times do
              gone = create(:user, :regular_user)
              create(:certification, user: gone)
              create(:exam, user: gone, training_session: record, status: "failed")
              record.users << gone
              gone.update_columns(deleted: true)
            end
          end
        end
        let(:rows_shown) { rows_in("#training-session-users-table td.user-name") }
      end
    end
  end

  describe "the open volunteer tasks" do
    before { vol_sign_in_as(:volunteer) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(volunteer_tasks_path) } }
      let(:add_rows) do ->(count) { count.times do
 create(:volunteer_task, :with_certifications, title: "Marker Task #{number}") end } end
      let(:rows_shown) { marked("Marker Task") }
    end
  end

  describe "the volunteer task requests" do
    before { sign_in_as(:staff) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(volunteer_task_requests_path) } }
      let(:add_rows) do
        lambda do |count|
          count.times do
            task = create(:volunteer_task, title: "Marker Task #{number}")
            create(:volunteer_task_request, :not_processed, volunteer_task: task,
                                                            user: create(:user, :volunteer_with_volunteer_program))
          end
        end
      end
      let(:rows_shown) { marked("Marker Task") }
    end
  end

  describe "the unclaimed CC money" do
    before { sign_in_as(:admin) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(admin_cc_moneys_path) } }
      let(:add_rows) do ->(count) { count.times do
 create(:cc_money, user: nil, linked: false, purchaser_email: "buyer#{number}@example.test") end } end
      let(:rows_shown) { -> { response.body.scan(/buyer\d+@example\.test/).uniq.size } }
    end
  end

  describe "the university programs" do
    before { sign_in_as(:admin) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(admin_uni_programs_index_path) } }
      let(:add_rows) do ->(count) { count.times do
 create(:uni_program, program: "Marker Program #{number}", faculty: "Faculty #{number}") end } end
      let(:rows_shown) { marked("Marker Program") }
    end
  end

  describe "the project proposals" do
    before { sign_in_as(:admin) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(project_proposals_path) } }
      let(:add_rows) do ->(count) { count.times do
 create(:project_proposal, :approved, title: "Marker Proposal #{number}") end } end
      let(:rows_shown) { marked("Marker Proposal") }
    end
  end

  describe "the change history" do
    before { sign_in_as(:admin) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(admin_admin_changes_path) } }
      let(:add_rows) do
        lambda do |count|
          count.times do
            create(:user, :regular_user, name: "Marker Member #{number}").record_change!(:account_locked, 
create(:user, :admin))
          end
        end
      end
      let(:rows_shown) { marked("Marker Member") }
    end
  end

  describe "the deleted repositories" do
    before { sign_in_as(:admin) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(admin_deleted_repositories_path) } }
      let(:add_rows) do
        lambda do |count|
          count.times do
            owner = create(:user, :regular_user)
            create(:repository, owner: owner, title: "Marker Gone #{number}", users: [owner]).hide!(by: owner)
          end
        end
      end
      let(:rows_shown) { marked("Marker Gone") }
    end
  end

  describe "the repositories a member likes" do
    let!(:member) { sign_in_as(:regular) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(likes_user_path(member.username)) } }
      let(:add_rows) do
        lambda do |count|
          count.times do
            repository = create(:repository, title: "Marker Liked #{number}", owner: create(:user, :regular_user))
            Like.create!(user: member, repository: repository)
          end
        end
      end
      let(:rows_shown) { marked("Marker Liked") }
    end
  end

  describe "the pending volunteer task requests (search)" do
    before { sign_in_as(:staff) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(search_pending_volunteer_task_requests_path, xhr: true) } }
      let(:add_rows) do
        lambda do |count|
          count.times do
            task = create(:volunteer_task, title: "Marker Task #{number}")
            create(:volunteer_task_request, :not_processed, volunteer_task: task,
                                                            user: create(:user, :volunteer_with_volunteer_program))
          end
        end
      end
      let(:rows_shown) { marked("Marker Task") }
    end
  end

  describe "a volunteer's own tasks" do
    let!(:volunteer) { vol_sign_in_as(:volunteer) }

    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:load_page) { -> { get(my_tasks_volunteer_tasks_path) } }
      let(:add_rows) do
        lambda do |count|
          count.times do
            task = create(:volunteer_task, :with_certifications, title: "Marker Task #{number}")
            create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer)
          end
        end
      end
      let(:rows_shown) { marked("Marker Task") }
    end
  end
end
