# frozen_string_literal: true

require "rails_helper"

# Admin::TeamsController (teams + memberships). Guests go to the login page, other non-admins to "/".
# Note: there is no destroy route/action for teams.

RSpec.describe "Admin teams", type: :request, mutant_expression: "Admin::TeamsController*" do
  include SpacesSpecHelpers

  let!(:captain) { create(:user, :staff) }
  let!(:member) { create(:user, :regular_user) }
  let!(:team) do
    Team.create!(name: "Alpha").tap { |t| TeamMembership.create!(team: t, user: captain, role: :captain) }
  end

  def role_of(user)
    TeamMembership.find_by(team: team, user: user)&.role
  end

  describe "role matrix" do
    let(:calls) do
      {
        index: -> { get admin_teams_path },
        show: -> { get admin_team_path(team) },
        new: -> { get new_admin_team_path },
        edit: -> { get edit_admin_team_path(team) },
        create: -> { post admin_teams_path, params: { team: { name: "X" }, captain: member.id } },
        update: -> { patch admin_team_path(team), params: { team: { name: "X" }, captain: captain.id } },
        add: -> { patch add_member_admin_team_path(team, member_id: member.id), params: { role: "lead" } },
        promote: -> { patch promote_member_admin_team_path(team, member_id: member.id) },
        demote: -> { patch demote_member_admin_team_path(team, member_id: member.id) },
        remove: -> { delete remove_member_admin_team_path(team, member_id: member.id) }
      }
    end

    %i[guest regular staff].each do |role|
      it "bounces #{role} to / without changes" do
        expect_bounced(role, calls, state: -> { [Team.order(:id).map(&:attributes), TeamMembership.order(:id).map(&:attributes)] })
      end
    end
  end

  context "as admin" do
    before { sign_in_as(:admin) }

    it "renders index, show, new and edit" do
      get admin_teams_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Alpha")
      get admin_team_path(team)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Team ##{team.id} - Alpha", captain.name)
      get new_admin_team_path
      expect(response).to have_http_status(:ok)
      get edit_admin_team_path(team)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("#{captain.name} (#{captain.username})")
    end

    describe "index", mutant_expression: "Admin::TeamsController#index" do
      def captain_cells
        Nokogiri::HTML5(response.body).css(".card").map do |card|
          [card.at_css(".card-title").text.strip, card.css(".card-text a").map { |a| [a.text, a["href"]] }]
        end
      end

      it "shows each team with its captain's linked name, or none, by team name" do
        gone = create(:user, :regular_user)
        TeamMembership.create!(team: Team.create!(name: "Charlie"), user: gone, role: :captain)
        TeamMembership.create!(team: Team.create!(name: "Bravo"), user: member, role: :lead)
        gone.update_columns(deleted: true)

        get admin_teams_path

        expect(captain_cells).to eq(
          [["Alpha", [[captain.name, user_path(captain.username)]]], ["Bravo", []], ["Charlie", []]]
        )
      end

      def member_texts
        Nokogiri::HTML5(response.body).css(".card").map do |card|
          [card.at_css(".card-title").text.strip, card.css(".card-text")[1].text.strip]
        end
      end

      it "counts each team's members, leaving out soft-deleted accounts, and a captain-only team counts one" do
        bravo = Team.create!(name: "Bravo")
        TeamMembership.create!(team: bravo, user: member, role: :lead)
        TeamMembership.create!(team: bravo, user: create(:user, :regular_user), role: :regular_member)
        gone = create(:user, :regular_user)
        TeamMembership.create!(team: bravo, user: gone, role: :regular_member)
        gone.update!(deleted: true)
        TeamMembership.create!(team: team, user: create(:user, :regular_user), role: :regular_member)

        get admin_teams_path

        expect(member_texts.map { |name, text| [name, text[/\d+/].to_i] }).to eq([["Alpha", 2], ["Bravo", 2]])
      end

      it "counts one member for a team with only a captain" do
        get admin_teams_path

        expect(member_texts.map { |name, text| [name, text[/\d+/].to_i] }).to eq([["Alpha", 1]])
      end

      it "runs the same number of queries however many teams there are" do
        add_team = lambda do |name|
          other = Team.create!(name: name)
          TeamMembership.create!(team: other, user: create(:user), role: :captain)
          TeamMembership.create!(team: other, user: create(:user), role: :lead)
        end
        add_team.call("More 0")
        get admin_teams_path
        two_teams = capture_queries { get admin_teams_path }.size

        2.times { |i| add_team.call("More #{i + 1}") }
        four_teams = capture_queries { get admin_teams_path }.size

        expect(four_teams).to eq(two_teams)
      end
    end

    describe "edit", mutant_expression: "Admin::TeamsController#edit" do
      def captain_options
        Nokogiri::HTML5(response.body).css("select#edit_captain_select option").map { |o| [o.text, o["value"].to_i] }
      end

      it "offers the captain first, then the team's other people by name ignoring case" do
        zed = create(:user, :regular_user, name: "Zed Member", username: "zedm")
        amy = create(:user, :regular_user, name: "amy Member", username: "amym")
        TeamMembership.create!(team: team, user: zed, role: :lead)
        TeamMembership.create!(team: team, user: amy, role: :regular_member)
        outsider = create(:user, :regular_user, name: "Elsewhere Person", username: "elsewhere")
        TeamMembership.create!(team: Team.create!(name: "Other"), user: outsider, role: :captain)

        get edit_admin_team_path(team)

        options = captain_options
        expect(options.first).to eq(["#{captain.name} (#{captain.username})", captain.id])
        others = options.reject { |_, id| id == captain.id }
        expect(others).to eq([["amy Member (amym)", amy.id], ["Zed Member (zedm)", zed.id]])
        expect(options.map(&:last)).not_to include(outsider.id)
      end

      it "lists the captain exactly once, first" do
        TeamMembership.create!(team: team, user: member, role: :regular_member)

        get edit_admin_team_path(team)

        expect(captain_options.map(&:last)).to eq([captain.id, member.id])
      end

      it "renders for a team with no captain, offering its members" do
        TeamMembership.where(team: team).delete_all
        TeamMembership.create!(team: team, user: member, role: :lead)

        get edit_admin_team_path(team)

        expect(response).to have_http_status(:ok)
        expect(captain_options).to eq([["#{member.name} (#{member.username})", member.id]])
      end
    end

    describe "show", mutant_expression: "Admin::TeamsController#show" do
      def listed_names
        Nokogiri::HTML5(response.body).css("tbody tr td:first-child").map { |td| td.text.strip }
      end

      it "lists captain, then leads, then regular members, each group by name ignoring case" do
        { "Zed Lead" => :lead, "adam Lead" => :lead,
          "Bob Regular" => :regular_member, "amy Regular" => :regular_member }
          .each do |name, role|
            TeamMembership.create!(team: team, user: create(:user, :regular_user, name: name), role: role)
          end

        get admin_team_path(team)

        expect(listed_names).to eq([captain.name, "adam Lead", "Zed Lead", "amy Regular", "Bob Regular"])
      end

      it "renders a team with a soft-deleted member" do
        gone = create(:user, :regular_user, name: "Gone Member")
        TeamMembership.create!(team: team, user: gone, role: :regular_member)
        gone.update_columns(deleted: true)

        get admin_team_path(team)

        expect(response).to have_http_status(:ok)
        expect(listed_names).to eq([captain.name])
      end

      it "renders a team whose captain has a soft-deleted account, listing the other members" do
        TeamMembership.create!(team: team, user: member, role: :lead)
        captain.update_columns(deleted: true)

        get admin_team_path(team)

        expect(response).to have_http_status(:ok)
        expect(listed_names).to eq([member.name])
      end
    end

    it "show redirects to the index when the team is unknown" do
      get admin_team_path(0)
      expect(response).to redirect_to(admin_teams_path)
      expect(flash[:alert]).to eq("Could not find team")
    end

    describe "create", mutant_expression: "Admin::TeamsController#create" do
      it "creates the team and makes the chosen user its captain" do
        expect { post admin_teams_path, params: { team: { name: "Beta" }, captain: member.id } }
          .to change(Team, :count).by(1).and change(TeamMembership, :count).by(1)
        expect(response).to redirect_to(admin_teams_path)
        expect(flash[:notice]).to eq("Successfully created team")
        expect(Team.find_by!(name: "Beta").captain).to eq(member)
      end

      it "requires a captain" do
        expect { post admin_teams_path, params: { team: { name: "Beta" } } }.not_to change(Team, :count)
        expect(response).to redirect_to(new_admin_team_path)
        expect(flash[:alert]).to eq("Please select a captain")
      end

      # A refused captain membership has no natural trigger for a new team, so the class-level writers are stubbed
      # to refuse it (the writer name is not part of the contract).
      it "creates neither the team nor a captainless team when the captain membership is refused" do
        refused = ActiveRecord::RecordInvalid.new(TeamMembership.new.tap { |tm| tm.errors.add(:user, "is refused") })
        allow(TeamMembership).to receive(:create!).and_raise(refused)
        allow(TeamMembership).to receive(:create).and_return(TeamMembership.new)
        expect { post admin_teams_path, params: { team: { name: "Beta" }, captain: member.id } }
          .to not_change(Team, :count).and not_change(TeamMembership, :count)
        expect(response).to redirect_to(new_admin_team_path)
        expect(flash[:alert]).to eq("The team was not created. User is refused")
      end

      it "rejects a blank name" do
        expect { post admin_teams_path, params: { team: { name: "" }, captain: member.id } }.not_to change(Team, :count)
        expect(response).to redirect_to(new_admin_team_path)
        expect(flash[:alert]).to eq("The team was not created. Name A team name is required.")
      end
    end

    describe "update", mutant_expression: "Admin::TeamsController#update" do
      it "renames and hands the captaincy over, demoting the old captain to lead" do
        TeamMembership.create!(team: team, user: member, role: :regular_member)
        patch admin_team_path(team), params: { team: { name: "Alpha2" }, captain: member.id }
        expect(response).to redirect_to(admin_teams_path)
        expect(flash[:notice]).to eq("Successfully updated team")
        expect(team.reload.name).to eq("Alpha2")
        expect(role_of(member)).to eq("captain")
        expect(role_of(captain)).to eq("lead")
      end

      it "promotes the chosen member when the team has no captain" do
        TeamMembership.where(team: team).destroy_all
        TeamMembership.create!(team: team, user: member, role: :lead)
        patch admin_team_path(team), params: { team: { name: "Alpha6" }, captain: member.id }
        expect(role_of(member)).to eq("captain")
        expect(team.reload.name).to eq("Alpha6")
      end

      it "keeps roles when the captain is unchanged" do
        patch admin_team_path(team), params: { team: { name: "Alpha3" }, captain: captain.id }
        expect(role_of(captain)).to eq("captain")
        expect(team.reload.name).to eq("Alpha3")
      end

      it "redirects to edit with an alert for a blank name" do
        patch admin_team_path(team), params: { team: { name: "" }, captain: captain.id }
        expect(response).to redirect_to(edit_admin_team_path)
        expect(flash[:alert]).to eq("The team was not updated. Name A team name is required.")
        expect(team.reload.name).to eq("Alpha")
      end

      # a missing or non-member captain is refused before anything changes
      it "refuses a missing captain and changes nothing" do
        patch admin_team_path(team), params: { team: { name: "Alpha4" } }
        expect(response).to redirect_to(edit_admin_team_path)
        expect(flash[:alert]).to eq("Please select a captain who is a member of the team.")
        expect(team.reload.name).to eq("Alpha")
        expect(role_of(captain)).to eq("captain")
      end

      it "refuses a captain who is not a member and changes nothing" do
        patch admin_team_path(team), params: { team: { name: "Alpha4" }, captain: member.id }
        expect(response).to redirect_to(edit_admin_team_path)
        expect(flash[:alert]).to eq("Please select a captain who is a member of the team.")
        expect(team.reload.name).to eq("Alpha")
        expect(role_of(captain)).to eq("captain")
        expect(role_of(member)).to be_nil
      end
    end

    describe "members",
      mutant_expression: [
        "Admin::TeamsController#add_member",
        "Admin::TeamsController#promote_member",
        "Admin::TeamsController#demote_member",
        "Admin::TeamsController#remove_member",
      ] do
      it "adds a member with the given role" do
        patch add_member_admin_team_path(team, member_id: member.id), params: { role: "lead" }
        expect(response).to redirect_to(admin_team_path(team.id))
        expect(flash[:notice]).to eq("Successfully added user.")
        expect(role_of(member)).to eq("lead")
      end

      it "refuses a second captain and a duplicate member" do
        patch add_member_admin_team_path(team, member_id: member.id), params: { role: "captain" }
        expect(flash[:alert]).to eq("The user was not added to the team. Role has already been taken")
        expect(role_of(member)).to be_nil
        patch add_member_admin_team_path(team, member_id: captain.id), params: { role: "lead" }
        expect(flash[:alert]).to eq("The user was not added to the team. User has already been taken")
      end

      # Two requests can both pass the uniqueness check; the database then refuses the second captain. The check is
      # skipped on the membership the controller builds so that the index is what refuses it.
      it "refuses a captain the database refuses, with the same message as the check" do
        membership = TeamMembership.new(team: team, user: member, role: :captain)
        allow(membership).to receive(:valid?).and_return(true)
        allow(TeamMembership).to receive(:new).and_return(membership)
        patch add_member_admin_team_path(team, member_id: member.id), params: { role: "captain" }
        expect(response).to redirect_to(admin_team_path(team.id))
        expect(flash[:alert]).to eq("The user was not added to the team. Role has already been taken")
        expect(role_of(member)).to be_nil
        expect(role_of(captain)).to eq("captain")
      end

      it "asks for a known role when the role is unknown" do
        patch add_member_admin_team_path(team, member_id: member.id), params: { role: "boss" }
        expect(flash[:alert]).to eq("Choose a role for the new member: regular member, lead or captain.")
        expect(role_of(member)).to be_nil
      end

      it "asks for a role when none is sent" do
        patch add_member_admin_team_path(team, member_id: member.id)
        expect(response).to redirect_to(admin_team_path(team.id))
        expect(flash[:alert]).to eq("Choose a role for the new member: regular member, lead or captain.")
        expect(role_of(member)).to be_nil
      end

      it "redirects to the index when the team or member is unknown" do
        patch add_member_admin_team_path(0, member_id: member.id), params: { role: "lead" }
        expect(response).to redirect_to(admin_teams_path)
        expect(flash[:alert]).to eq("Could not find team")
        patch add_member_admin_team_path(team, member_id: 0), params: { role: "lead" }
        expect(response).to redirect_to(admin_teams_path)
        expect(flash[:alert]).to eq("Couldn't find member")
      end

      it "promotes regular members to lead only, and demotes leads to regular only" do
        TeamMembership.create!(team: team, user: member, role: :regular_member)
        patch promote_member_admin_team_path(team, member_id: member.id)
        expect(flash[:notice]).to eq("Successfully promoted member.")
        expect(role_of(member)).to eq("lead")
        patch promote_member_admin_team_path(team, member_id: member.id)
        expect(flash[:alert]).to eq("The member was not promoted. Only regular team members can be promoted to team lead.")
        patch demote_member_admin_team_path(team, member_id: member.id)
        expect(flash[:notice]).to eq("Successfully demoted member.")
        expect(role_of(member)).to eq("regular_member")
        patch demote_member_admin_team_path(team, member_id: member.id)
        expect(flash[:alert]).to eq("The member was not demoted. Only team leads can be demoted to regular member.")
        patch demote_member_admin_team_path(team, member_id: captain.id)
        expect(role_of(captain)).to eq("captain")
      end

      it "reports users who are not on the team" do
        [
          -> { patch promote_member_admin_team_path(team, member_id: member.id) },
          -> { patch demote_member_admin_team_path(team, member_id: member.id) },
          -> { delete remove_member_admin_team_path(team, member_id: member.id) }
        ].each do |call|
          call.call
          expect(response).to redirect_to(admin_team_path(team.id))
          expect(flash[:alert]).to eq("Couldn't find the user in the team.")
        end
      end

      it "removes a member but never the captain" do
        TeamMembership.create!(team: team, user: member, role: :regular_member)
        delete remove_member_admin_team_path(team, member_id: member.id)
        expect(flash[:notice]).to eq("Successfully removed the member from the team.")
        expect(role_of(member)).to be_nil
        delete remove_member_admin_team_path(team, member_id: captain.id)
        expect(flash[:alert]).to eq("You can't remove the captain.")
        expect(role_of(captain)).to eq("captain")
      end
    end
  end
end
