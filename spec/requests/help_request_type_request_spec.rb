# frozen_string_literal: true

require "rails_helper"

# The help form's "Type of request": kept with the request, shown in its mails and in the filed issue. Only the web
# form takes it; the apps' endpoints do not.
RSpec.describe "Help request type", type: :request do
  let(:team) { "uottawa.makerepo@gmail.com" }
  let(:fields) do
    { name: "Pat Visitor", email: "pat@example.test", subject: "Booking does not work",
      comments: "I cannot book the room" }
  end
  let(:filed_issue) { { reporter: "Pat Visitor", title: "Booking does not work", body: "I cannot book the room" } }
  let(:issues) { [] }
  let(:deliveries) { ActionMailer::Base.deliveries }

  before do
    block_external_http!
    allow_any_instance_of(GithubIssuesService).to receive(:create_issue) do |_service, **issue|
      issues << issue
      { number: 9 }
    end
    deliveries.clear
  end

  def mail_to(address) = CGI.unescapeHTML(deliveries.find { |m| m.to == [address] }.body.decoded)

  def all_mail_text = deliveries.map { |m| CGI.unescapeHTML(m.body.decoded) }.join

  def submit_form(extra = {}, **params)
    perform_enqueued_jobs { post help_path, params: { help: fields.merge(extra) }.merge(params) }
  end

  describe "a request with no type" do
    it "from the web form, signed in, is filed and mailed with no type line" do
      user = sign_in_as(:regular, name: "Pat Visitor", locale: "fr")
      submit_form
      expect(response).to redirect_to(help_path)
      expect(issues).to eq([filed_issue])
      expect(deliveries.map(&:to)).to contain_exactly([team], [user.email])
      expect(all_mail_text).to include("I cannot book the room")
      expect(all_mail_text).not_to match(/Type of request|Type de demande/)
    end

    it "from the web form, as a guest, is filed and mailed with no type line" do
      submit_form
      expect(issues).to eq([filed_issue])
      expect(deliveries.map(&:to)).to eq([[team]])
      expect(all_mail_text).not_to include("Type of request")
    end

    it "saved earlier is filed and mailed with no type line" do
      help = Help.create!(fields.merge(source: Help::HELP_PAGE))
      perform_enqueued_jobs { HelpFilingJob.perform_now(help.id) }
      expect(issues).to eq([filed_issue])
      expect(deliveries.map(&:to)).to eq([[team]])
      expect(all_mail_text).not_to include("Type of request")
    end
  end

  describe "the apps' endpoints" do
    let(:user) { create(:user, :regular_user, name: "Pat Visitor") }
    let(:headers) do
      { "Authorization" => "Bearer #{ApiAccessToken.issue(user).first}", "Content-Type" => "application/json" }
    end
    let(:posted) { fields.merge(type_of_request: "Technical issue") }

    def expect_no_type_kept
      expect(Help.last.attributes["type_of_request"]).to be_nil
      expect(issues).to eq([filed_issue])
      expect_no_type_mailed
    end

    def expect_no_type_mailed
      expect(deliveries.map(&:to)).to contain_exactly([team], [user.email])
      expect(all_mail_text).not_to match(/Type of request|Technical issue/)
    end

    it "PUT /send_email answers as before and takes no type" do
      headers["Authorization"] = "Bearer #{user.token}"
      perform_enqueued_jobs { put "/send_email", params: posted.to_json, headers: headers }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("status" => "sent")
      expect_no_type_kept
    end

    it "POST /api/v1/support_requests answers as before and takes no type" do
      perform_enqueued_jobs { post "/api/v1/support_requests", params: posted.to_json, headers: headers }
      expect(response).to have_http_status(:accepted)
      expect(response.parsed_body).to eq("status" => "accepted")
      expect_no_type_kept
    end
  end
end
