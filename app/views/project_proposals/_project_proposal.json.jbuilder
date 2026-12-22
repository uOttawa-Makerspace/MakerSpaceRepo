# frozen_string_literal: true

json.extract! project_proposal,
              :id,
              :user_id,
              :admin_id,
              :approved,
              :title,
              :description,
              :youtube_link,
              :created_at,
              :updated_at,
              :area
json.extract!(project_proposal, :client_type) if ProjectProposal.client_visible_to?(current_user)
json.url project_proposal_path(project_proposal, format: :json)
# the submitter's name/email and the client are contact details; only
# the proposal's owner and admins get them.
if project_proposal.editable_by?(current_user)
  json.extract! project_proposal, :username, :email, :client
end
