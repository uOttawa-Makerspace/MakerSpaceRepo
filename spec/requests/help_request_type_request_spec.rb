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

  def submit_form(typed = {}, beside = {})
    perform_enqueued_jobs { post help_path, params: { help: fields.merge(typed) }.merge(beside) }
  end

  describe "a type chosen on the web form" do
    let(:types) { ["General question", "Technical issue", "Feature request", "Other"] }

    def chosen_option
      Nokogiri::HTML(response.body).at_css("select[name='help[type_of_request]'] option[selected]")&.[]("value")
    end

    it "is kept with a guest's request, in the team mail and in the filed issue" do
      submit_form(type_of_request: "Technical issue")

      expect(Help.last.type_of_request).to eq("Technical issue")
      expect(deliveries.map(&:to)).to eq([[team]])
      expect(mail_to(team)).to include("Type of request: Technical issue")
      expect(issues).to eq([filed_issue.merge(body: "**Type of request:** Technical issue\n\nI cannot book the room")])
    end

    it "is kept for each of the four types" do
      types.each { |type| submit_form(type_of_request: type) }

      expect(Help.order(:id).pluck(:type_of_request)).to eq(types)
    end

    it "is named in the reporter's language in their copy, and in English in the team's" do
      user = sign_in_as(:regular, locale: "fr")
      submit_form(type_of_request: "Feature request")

      expect(mail_to(user.email)).to include("Type de demande : Demande de fonctionnalité")
      expect(mail_to(user.email)).not_to include("Feature request")
      expect(mail_to(team)).to include("Type of request: Feature request")
      expect(mail_to(team)).not_to include("Type de demande")
    end

    it "left blank counts as none" do
      submit_form(type_of_request: "")

      expect(response).to redirect_to(help_path)
      expect(Help.last.type_of_request).to be_nil
      expect(all_mail_text).not_to include("Type of request")
      expect(issues).to eq([filed_issue])
    end

    it "outside the list is refused in English and French: nothing saved, mailed or filed" do
      expect { submit_form(type_of_request: "Refund @everyone") }.not_to change(Help, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("Your issue was not submitted. Type of request Selection is not valid.")

      expect { submit_form({ type_of_request: "Refund" }, locale: "fr") }.not_to change(Help, :count)
      expect(flash[:alert]).to start_with("Votre demande n'a pas été soumise. Type de demande ")
      expect(deliveries).to be_empty
      expect(issues).to be_empty
    end

    it "counts toward the length of the filed issue" do
      submit_form(type_of_request: "Other", comments: "c" * (Help::ISSUE_BODY_MAX - 10))

      body = issues.sole[:body]
      expect(body.length).to eq(Help::ISSUE_BODY_MAX)
      expect(body).to start_with("**Type of request:** Other\n\nccc").and end_with(Help::TRUNCATED_BODY)
    end

    it "stays chosen when the form is refused for another field" do
      submit_form(type_of_request: "Feature request", subject: "short")

      expect(response).to have_http_status(:unprocessable_content)
      expect(chosen_option).to eq("Feature request")
    end

    it "stays chosen when the captcha check fails" do
      allow(TurnstileHelper).to receive(:verification_enabled?).and_return(true)
      stub_request(:post, TurnstileHelper::TURNSTILE_SITEVERIFY_ENDPOINT)
        .to_return(status: 200, body: { success: false }.to_json)
      submit_form({ type_of_request: "Other" }, "cf-turnstile-response": "bad-token")

      expect(response).to have_http_status(:unprocessable_content)
      expect(chosen_option).to eq("Other")
    end

    it "stays chosen when the rate limit is reached" do
      counts = Hash.new(0)
      allow(RateLimitCounter).to receive(:increment) { |key, *| counts[key] += 1 }
      6.times { submit_form(type_of_request: "Technical issue") }

      expect(response).to have_http_status(:too_many_requests)
      expect(chosen_option).to eq("Technical issue")
    end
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
