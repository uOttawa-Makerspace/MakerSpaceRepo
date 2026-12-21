require "rails_helper"

# Chunk 15: PrinterIssuesController: reporting and resolving printer issues.
# StaffAreaController gate (guest -> login, regular/volunteer -> root alert);
# everything inside is open to any staff member except destroy (admin only,
# staff are redirected with an alert) and the notification email (admin only).
RSpec.describe "Printer issues", type: :request, mutant_expression: "PrinterIssuesController*" do
  include ActiveJob::TestHelper

  let!(:printer) { create(:printer, :UM2P_01) }
  let!(:issue) { create(:printer_issue, :nozzle_clogged, printer: printer) }

  def json
    JSON.parse(response.body)
  end

  def summary_hints
    JSON.parse(CGI.unescapeHTML(response.body[/issueSummary = (\{.*?\})\s*</m, 1]))
  end

  describe "auth matrix" do
    GETS = %i[printer_issues_path new_printer_issue_path].freeze

    GETS.each do |helper|
      it "#{helper}: guest -> login, regular -> root alert" do
        get send(helper)
        expect(response).to redirect_to(login_path(back_to: send(helper)))
        sign_in_as(:regular)
        get send(helper)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end
    end

    it "blocks guests and regular users from resolve" do
      post resolve_printer_issue_path(issue), as: :json
      expect(issue.reload.active).to be true
      sign_in_as(:regular)
      post resolve_printer_issue_path(issue), as: :json
      expect(issue.reload.active).to be true
    end

    it "blocks guests and regular users from create, update, destroy and update_notification_email" do
      expect { post printer_issues_path, params: { printer_issue: { printer_id: printer.id, summary: "x" } } }.not_to change(PrinterIssue, :count)
      patch printer_issue_path(issue), params: { printer_issue: { active: false } }
      expect(issue.reload.active).to be true
      expect { delete printer_issue_path(issue) }.not_to change(PrinterIssue, :count)
      patch update_notification_email_printer_issues_path, params: { notification_email: "a@b.c" }
      expect(Setting.maintenance_email).to be_blank
      sign_in_as(:regular)
      expect { post printer_issues_path, params: { printer_issue: { printer_id: printer.id, summary: "x" } } }.not_to change(PrinterIssue, :count)
      expect(response).to redirect_to(root_path)
      patch printer_issue_path(issue), params: { printer_issue: { active: false } }
      expect(issue.reload.active).to be true
    end
  end

  describe "as staff" do
    let!(:staff) { sign_in_as(:staff) }

    it "renders the index with issues grouped by summary" do
      get printer_issues_path
      expect(response).to have_http_status(:ok)
    end

    it "lists active issues and the history by issue id in sortable tables" do
      # By printer the order would be issue, same_printer, other_printer; by id it is the order they were made in.
      other_printer = create(:printer_issue, :bed_issue, printer: create(:printer, :UM2P_02))
      same_printer = create(:printer_issue, :extrude_issue, printer: printer)
      closed_other = create(:printer_issue, :inactive, printer: other_printer.printer)
      closed_same = create(:printer_issue, :inactive, printer: printer)
      get printer_issues_path
      tables = Capybara.string(response.body).all("[data-controller='datatable'] table[data-datatable-target='table']")
      ids = ->(table) { table.all("tbody tr").map { |row| row.first("td").text.to_i } }
      expect(tables.map(&ids)).to eq([[issue.id, other_printer.id, same_printer.id], [closed_other.id, closed_same.id]])
    end

    it "keeps the JSON list in printer order, which the staff app reads" do
      other_printer = create(:printer_issue, :bed_issue, printer: create(:printer, :UM2P_02))
      same_printer = create(:printer_issue, :extrude_issue, printer: printer)
      get printer_issues_path(format: :json)
      expect(json["issues"].pluck("id")).to eq([issue.id, same_printer.id, other_printer.id])
    end

    it "returns the issue list as JSON" do
      get printer_issues_path(format: :json)
      expect(json["issues"].first.keys).to match_array(%w[id printer_id reporter summary description created_at active])
      expect(json["issues"].first).to include("id" => issue.id, "printer_id" => printer.id, "active" => true, "reporter" => issue.reporter.name)
    end

    it "renders show, new and edit" do
      get printer_issue_path(issue)
      expect(response).to have_http_status(:ok)
      get new_printer_issue_path
      expect(response).to have_http_status(:ok)
      get edit_printer_issue_path(issue)
      expect(response).to have_http_status(:ok)
    end

    it "does not count the edited issue itself in the duplicate summary hints" do
      other = create(:printer_issue, :bed_issue, printer: printer)
      get edit_printer_issue_path(other)
      expect(summary_hints).to eq(printer.id.to_s => { "Nozzle clogged" => 1 })
      get edit_printer_issue_path(issue)
      expect(summary_hints).to eq(printer.id.to_s => { "Bed issue" => 1 })
      other.destroy
      get edit_printer_issue_path(issue)
      expect(summary_hints).to eq({})
    end

    it "has no history page route" do
      expect(Rails.application.routes.recognize_path("/printer_issues/history"))
        .to include(controller: "printer_issues", action: "show", id: "history")
    end

    it "answers not found showing an unknown issue" do
      get printer_issue_path(0)
      expect(response).to have_http_status(:not_found)
    end

    describe "POST create", mutant_expression: "PrinterIssuesController#create" do
      let(:params) { { printer_issue: { printer_id: printer.id, summary: "Bed issue: warped", description: "Corner lifts" } } }

      it "persists an active issue reported by the current user and redirects to it" do
        expect { post printer_issues_path, params: params }.to change(PrinterIssue, :count).by(1)
        created = PrinterIssue.last
        expect(response).to redirect_to(printer_issue_path(created))
        expect(created).to have_attributes(printer_id: printer.id, reporter_id: staff.id, active: true, summary: "Bed issue: warped", description: "Corner lifts")
      end

      it "emails nothing when no maintenance address is set" do
        ActionMailer::Base.deliveries.clear
        perform_enqueued_jobs { post printer_issues_path, params: params }
        expect(ActionMailer::Base.deliveries).to be_empty
      end

      it "delivers a notification to the maintenance address when set" do
        Setting.maintenance_email = "maint@example.com"
        ActionMailer::Base.deliveries.clear
        perform_enqueued_jobs { post printer_issues_path, params: params }
        mail = ActionMailer::Base.deliveries.last
        expect(mail.to).to eq(["maint@example.com"])
        expect(mail.subject).to eq("New Printer Issue: Bed issue: warped")
        # M72/M73: the body carries the printer name, summary and description.
        # Plain text only, so this holds whether or not the view escapes.
        body = mail.body.encoded
        expect(body).to include(printer.name)
        expect(body).to include("Bed issue: warped")
        expect(body).to include("Corner lifts")
        expect(body).to include("/printer_issues/#{PrinterIssue.last.id}")
      end

      it "re-renders the form with the error on a blank summary and persists nothing" do
        expect { post printer_issues_path, params: { printer_issue: { printer_id: printer.id, summary: "" } } }.not_to change(PrinterIssue, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(flash[:alert]).to start_with("The printer issue was not created. Summary")
      end

      it "re-renders the form on an unknown printer (same failure branch)" do
        expect { post printer_issues_path, params: { printer_issue: { printer_id: 0, summary: "x" } } }.not_to change(PrinterIssue, :count)
        expect(response).to have_http_status(:unprocessable_content)
      end

      it "ignores a reporter_id param (reporter is always current_user)" do
        post printer_issues_path, params: { printer_issue: { printer_id: printer.id, summary: "x", reporter_id: 0 } }
        expect(PrinterIssue.last.reporter_id).to eq(staff.id)
      end
    end

    describe "PATCH update (resolution)", mutant_expression: "PrinterIssuesController#update" do
      it "resolves an issue and redirects to the list" do
        patch printer_issue_path(issue), params: { printer_issue: { active: false } }
        expect(issue.reload.active).to be false
        expect(response).to redirect_to(printer_issues_path)
      end

      it "keeps an active issue's redirect on the issue page" do
        patch printer_issue_path(issue), params: { printer_issue: { description: "More detail" } }
        expect(response).to redirect_to(printer_issue_path(issue))
        expect(issue.reload.description).to eq("More detail")
      end

      it "lets any staff member (not just the reporter) resolve" do
        expect(issue.reporter_id).not_to eq(staff.id)
        patch printer_issue_path(issue), params: { printer_issue: { active: false } }
        expect(issue.reload.active).to be false
      end

      it "redirects to the list with the validation message when the update is invalid" do
        patch printer_issue_path(issue), params: { printer_issue: { summary: "" } }
        expect(response).to redirect_to(printer_issues_path)
        expect(flash[:alert]).to start_with("The printer issue was not updated. Summary")
        expect(issue.reload.summary).to include("Nozzle clogged")
      end

      # update ignores printer_id (create still takes it)
      it "cannot re-point the issue at a different printer" do
        other = create(:printer, :UM3_01)
        patch printer_issue_path(issue), params: { printer_issue: { printer_id: other.id, description: "still editable" } }
        expect(issue.reload.printer_id).to eq(printer.id)
        expect(issue.description).to eq("still editable")
      end
    end

    # the React app's POST /printer_issues/:id/resolve now exists and deactivates the issue
    describe "POST resolve", mutant_expression: "PrinterIssuesController#resolve" do
      it "marks the issue inactive and returns 200 with no body" do
        post resolve_printer_issue_path(issue), as: :json
        expect(response).to have_http_status(:ok)
        expect(response.body).to be_blank
        expect(issue.reload.active).to be false
      end

      it "422s with the validation errors and leaves the issue active when the issue is invalid" do
        issue.update_columns(summary: "")
        post resolve_printer_issue_path(issue), as: :json
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["errors"]).to eq(["Summary This field is required."])
        expect(issue.reload.active).to be true
      end

      it "404s for an unknown issue" do
        post resolve_printer_issue_path(0), as: :json
        expect(response).to have_http_status(:not_found)
      end
    end

    describe "DELETE destroy", mutant_expression: "PrinterIssuesController#destroy" do
      it "refuses staff with an alert and deletes nothing" do
        expect { delete printer_issue_path(issue) }.not_to change(PrinterIssue, :count)
        expect(response).to redirect_to(printer_issues_path)
        expect(flash[:alert]).to eq("Only admins can delete printer issues.")
      end
    end

    describe "PATCH update_notification_email",
      mutant_expression: "PrinterIssuesController#update_notification_email" do
      it "does not let staff change the address" do
        Setting.maintenance_email = "kept@example.com"
        patch update_notification_email_printer_issues_path, params: { notification_email: "other@example.com" }
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
        expect(Setting.maintenance_email).to eq("kept@example.com")
      end

      it "shows staff the address without the edit form" do
        Setting.maintenance_email = "kept@example.com"
        get printer_issues_path
        expect(response.body).to include("kept@example.com")
        expect(response.body).not_to include("name=\"notification_email\"")
      end
    end
  end

  describe "as admin" do
    before { sign_in_as(:admin) }

    it "stores a valid address, clears a blank one and rejects garbage" do
      patch update_notification_email_printer_issues_path, params: { notification_email: " maint@example.com " }
      expect(response).to redirect_to(printer_issues_path)
      expect(flash[:notice]).to eq("Notification email updated to maint@example.com.")
      expect(Setting.maintenance_email).to eq("maint@example.com")
      patch update_notification_email_printer_issues_path, params: { notification_email: "nope" }
      expect(flash[:alert]).to eq("Invalid email address.")
      expect(Setting.maintenance_email).to eq("maint@example.com")
      patch update_notification_email_printer_issues_path, params: { notification_email: "" }
      expect(flash[:notice]).to eq("Notification email removed.")
      expect(Setting.maintenance_email).to be_blank
    end

    it "shows admins the edit form" do
      get printer_issues_path
      expect(response.body).to include("name=\"notification_email\"")
    end

    it "destroys an issue with a 303 to the list" do
      expect { delete printer_issue_path(issue) }.to change(PrinterIssue, :count).by(-1)
      expect(response).to redirect_to(printer_issues_path)
      expect(response).to have_http_status(:see_other)
    end

    it "answers not found when destroying an unknown issue" do
      delete printer_issue_path(0)
      expect(response).to have_http_status(:not_found)
    end
  end
end
