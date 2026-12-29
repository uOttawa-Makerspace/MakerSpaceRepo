class PrinterIssuesController < StaffAreaController
  include AdminOnly
  layout "staff_area"

  before_action :ensure_admin, only: :update_notification_email

  def index
    @issues = PrinterIssue.order(:printer_id)
    @issues_summary = PrinterIssue.group_by_summary(@issues.filter(&:active))

    @maintenance_email = Setting.maintenance_email

    respond_to do |format|
      format.html do
        preload_for_list({ printer: :printer_type }, :display_reporter)
      end
      format.json do
        preload_for_list(:reporter)
        render json: {
          issues: @issues.map do |issue|
            {
              id: issue.id,
              printer_id: issue.printer_id,
              reporter: issue.reporter&.name,
              summary: issue.summary,
              description: issue.description,
              created_at: issue.created_at,
              active: issue.active
            }
          end
        }
      end
    end
  end

  def show
    @issue = PrinterIssue.find(params[:id])
  end

  def new
    @issue ||= PrinterIssue.new
    @printers = Printer.with_type.to_a
    @issueSummary = Printer.active_issue_counts(@printers, except: @issue.id)
  end

  def create
    printer = Printer.find_by(id: printer_issue_params[:printer_id])
    @issue =
      PrinterIssue.new(
        printer: printer,
        summary: printer_issue_params[:summary],
        description: printer_issue_params[:description],
        reporter: current_user,
        active: true
      )

    if @issue.save
      redirect_to @issue, alert: (I18n.t("errors.printers.notification_not_sent") unless send_notification_email(@issue))
    else
      new
      flash.now[:alert] = validation_message(@issue, "errors.printers.issue_not_created")
      render :new, status: :unprocessable_content
    end
  end

  def edit
    @issue = PrinterIssue.find(params[:id])
    new
    render :new, locals: { is_edit: true }
  end

  def update
    # Ideally, all updates happen from /printer_issues
    issue = PrinterIssue.find(params[:id])
    unless issue.update(printer_issue_params.except(:printer_id))
      flash[:alert] = validation_message(issue, "errors.printers.issue_not_updated")
      return redirect_to printer_issues_path
    end
    if issue.active
      redirect_to issue
    else
      redirect_to printer_issues_path
    end
  end

  # POST /printer_issues/:id/resolve (MakerRepo React app): same as the staff
  # UI's resolve (PrinterIssue#resolve!).
  def resolve
    issue = PrinterIssue.find(params[:id])
    issue.resolve!
    head :ok
  rescue ActiveRecord::RecordInvalid => e
    render json: { errors: e.record.errors.full_messages }, status: :unprocessable_content
  end

  def destroy
    unless current_user.admin?
      redirect_to printer_issues_path, alert: I18n.t("errors.printers.issue_delete_admin_only")
      return
    end
    issue = PrinterIssue.find(params[:id])
    flash[:alert] = validation_message(issue, "errors.printers.issue_not_deleted") unless issue.destroy
    redirect_to printer_issues_path, status: :see_other
  end

  def update_notification_email
    email = params[:notification_email].to_s.strip

    if email.blank?
      Setting.maintenance_email = nil
      flash[:notice] = "Notification email removed."
    elsif email.match?(/\A[^@\s]+@[^@\s]+\z/)
      Setting.maintenance_email = email
      flash[:notice] = "Notification email updated to #{email}."
    else
      flash[:alert] = "Invalid email address."
    end

    redirect_to printer_issues_path
  end

  private

  # Loaded onto the records already read for the summary, so the summary shares them. The page names each issue's
  # printer and shows deleted reporters (:display_reporter); the JSON list names no printer and leaves them out.
  def preload_for_list(*associations)
    ActiveRecord::Associations::Preloader.new(records: @issues.to_a, associations: associations).call
  end

  def printer_issue_params
    params.require(:printer_issue).permit(
      :printer_id,
      :summary,
      :description,
      :active
    )
  end

  # Queues the maintenance notification; false when the queue refused it (reported). The issue is
  # already saved, so that is a notice to the reporter and not an error page.
  def send_notification_email(issue)
    recipient = Setting.maintenance_email
    return true if recipient.blank?

    MsrMailer.new_printer_issue(issue, recipient).deliver_later
    true
  rescue ActiveJob::EnqueueError, ActiveRecord::ActiveRecordError => e
    report_unexpected(e, source: "printer_issues#create")
    false
  end
end