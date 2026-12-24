# frozen_string_literal: true

require "rails_helper"

# POST /staff_dashboard/import_excel: a spreadsheet whose first column names the users (by email,
# name or username) to sign in to the staff member's space for the standard session length. The
# spreadsheets are built here, with made-up names.
RSpec.describe "Staff dashboard import_excel",
  type: :request,
  mutant_expression: ["StaffDashboardController#import_excel", "StaffDashboardController#read_spreadsheet",
                      "StaffDashboardController#listed_labels", "StaffDashboardController#sign_in_listed_users"] do
  include ActiveSupport::Testing::TimeHelpers

  let!(:space) { create(:space) }
  let!(:other_space) { create(:space) }
  let!(:staff) { sign_in_as(:staff, space: space) }
  let(:xlsx_type) { "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" }
  let(:tempfiles) { [] }

  after { tempfiles.each(&:close!) }

  # An uploaded .xlsx whose rows are the given arrays (nil is an empty cell).
  def workbook(rows, name: "visitors.xlsx")
    file = Tempfile.new(["visitors", ".xlsx"])
    tempfiles << file
    package = Axlsx::Package.new
    package.workbook.add_worksheet(name: "Sheet1") { |sheet| rows.each { |row| sheet.add_row(row) } }
    package.serialize(file.path)
    Rack::Test::UploadedFile.new(file.path, xlsx_type, original_filename: name)
  end

  def raw_upload(name, content)
    file = Tempfile.new([File.basename(name, ".*"), File.extname(name)], binmode: true)
    tempfiles << file
    file.write(content)
    file.flush
    Rack::Test::UploadedFile.new(file.path, "application/octet-stream", original_filename: name)
  end

  def import(rows)
    post "/staff_dashboard/import_excel", params: { file: workbook(rows) }
  end

  def signed_in_ids(in_space = space)
    LabSession.where(space: in_space).active.pluck(:user_id)
  end

  # An uploaded .xls (the older binary format) whose rows are the given arrays.
  def legacy_workbook(rows, name: "visitors.xls")
    file = Tempfile.new(["visitors", ".xls"])
    tempfiles << file
    book = Spreadsheet::Workbook.new
    sheet = book.create_worksheet
    rows.each_with_index { |row, index| sheet.row(index).replace(row) }
    book.write(file.path)
    Rack::Test::UploadedFile.new(file.path, "application/vnd.ms-excel", original_filename: name)
  end

  describe "an .xls file" do
    it "signs in the users listed in its first column, from its first row" do
      first_row = create(:user, :regular_user, username: "legacyfirst")
      second_row = create(:user, :regular_user, username: "legacysecond")

      post "/staff_dashboard/import_excel", params: { file: legacy_workbook([["LegacyFirst", "x"], ["legacysecond"]]) }

      expect(signed_in_ids).to contain_exactly(first_row.id, second_row.id)
      expect(flash[:notice]).to eq("The file has been processed and users have been signed in ! ")
    end

    it "is read as .xlsx when the name says so, so an .xls body under an .xlsx name cannot be read" do
      create(:user, :regular_user, username: "wrongname")

      post "/staff_dashboard/import_excel", params: { file: legacy_workbook([["wrongname"]], name: "visitors.xlsx") }

      expect(signed_in_ids).to be_empty
      expect(flash[:alert]).to start_with("The file could not be read as a spreadsheet.")
    end
  end

  describe "a workbook with nothing in it" do
    it "is processed without signing anyone in or reporting a problem" do
      reports = []
      allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }

      expect { import([]) }.not_to change(LabSession, :count)

      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:notice]).to eq("The file has been processed and users have been signed in ! ")
      expect(flash[:alert]).to be_nil
      expect(reports).to be_empty
    end
  end

  describe "the users it signs in" do
    it "matches a user by username, by email or by name, whatever the letter case" do
      by_username = create(:user, :regular_user, username: "importbyname1")
      by_email = create(:user, :regular_user, email: "import.by.mail@example.com")
      by_name = create(:user, :regular_user, name: "Import Byname Person")

      import([["IMPORTBYNAME1"], ["Import.By.Mail@Example.com"], ["import BYNAME person"]])

      expect(signed_in_ids).to contain_exactly(by_username.id, by_email.id, by_name.id)
    end

    it "reads every row from the first one, with no header row skipped" do
      first_row = create(:user, :regular_user, username: "firstrowuser")
      second_row = create(:user, :regular_user, username: "secondrowuser")

      import([["firstrowuser"], ["secondrowuser"]])

      expect(signed_in_ids).to contain_exactly(first_row.id, second_row.id)
    end

    it "reads only the first column of a row" do
      listed = create(:user, :regular_user, username: "columnone")
      beside = create(:user, :regular_user, username: "columntwo")

      import([["columnone", "columntwo"]])

      expect(signed_in_ids).to eq([listed.id])
      expect(signed_in_ids).not_to include(beside.id)
    end

    it "skips empty rows and empty cells without reporting them" do
      listed = create(:user, :regular_user, username: "afterblank")

      import([[nil], ["afterblank"], [nil, "afterblank"]])

      expect(signed_in_ids).to eq([listed.id])
      expect(flash[:alert]).to be_nil
      expect(flash[:alert_yellow]).to be_nil
    end

    it "signs in the newest account when a cell matches several users" do
      older = create(:user, :regular_user, name: "sharedlabel", username: "sharedolder")
      newest = create(:user, :regular_user, username: "sharedlabel")
      # Updating the older row moves it after the newer one in the table's storage order.
      older.touch

      import([["sharedlabel"]])

      expect(signed_in_ids).to eq([newest.id])
    end

    it "signs the users in to the staff member's space only, for six hours" do
      visitor = create(:user, :regular_user, username: "sixhours")

      freeze_time do
        import([["sixhours"]])

        session = LabSession.sole
        expect(session).to have_attributes(user_id: visitor.id, space_id: space.id, sign_in_time: Time.zone.now,
                                           sign_out_time: 6.hours.from_now)
      end
      expect(signed_in_ids(other_space)).to be_empty
    end

    it "keeps one session for a user listed twice or already signed in" do
      visitor = create(:user, :regular_user, username: "alreadyin")
      create(:lab_session, user: visitor, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      other = create(:user, :regular_user, username: "listedtwice")

      expect { import([["alreadyin"], ["listedtwice"], ["listedtwice"]]) }.to change(LabSession, :count).by(1)

      expect(signed_in_ids).to contain_exactly(visitor.id, other.id)
    end
  end

  describe "what the staff member is told" do
    it "says the file was processed and shows nothing else when every row matched" do
      create(:user, :regular_user, username: "allfound")

      import([["allfound"]])

      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:notice]).to eq("The file has been processed and users have been signed in ! ")
      expect(flash[:alert]).to be_nil
      expect(flash[:alert_yellow]).to be_nil
    end

    it "counts the rows that matched nobody and lists them in lower case, in file order" do
      create(:user, :regular_user, username: "foundone")

      import([["Nobody Here"], ["foundone"], ["Another.Stranger@Example.com"]])

      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:notice]).to eq("The file has been processed and users have been signed in ! ")
      expect(flash[:alert_yellow]).to eq(
        "Please note that 2 user(s) did not get signed in because they were not found in the system."
      )
      expect(flash[:alert]).to eq("Users with error: nobody here, another.stranger@example.com")
      expect(LabSession.count).to eq(1)
    end

    it "gives the same answers in French" do
      create(:user, :regular_user, username: "frenchfound")
      post "/staff_dashboard/import_excel", params: { locale: "fr", file: workbook([["frenchfound"], ["Inconnu"]]) }

      expect(flash[:notice]).to eq(I18n.t("staff_dashboard.flash.import_done", locale: :fr))
      expect(flash[:alert]).to eq(I18n.t("staff_dashboard.flash.import_errors", users: "inconnu", locale: :fr))
    end
  end

  describe "files it refuses" do
    it "asks for a file when none is sent" do
      expect { post "/staff_dashboard/import_excel" }.not_to change(LabSession, :count)

      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:alert]).to eq("Choose a spreadsheet (.xls or .xlsx) of users to sign in.")
      expect(flash[:notice]).to be_nil
    end

    it "names a file whose extension is not .xls or .xlsx" do
      expect { post "/staff_dashboard/import_excel", params: { file: raw_upload("people.csv", "a\n") } }
        .not_to change(LabSession, :count)

      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:alert]).to eq("people.csv is not a spreadsheet. Upload an .xls or .xlsx file.")
      expect(flash[:notice]).to be_nil
    end

    it "refuses an extension that only ends like a spreadsheet's" do
      post "/staff_dashboard/import_excel", params: { file: raw_upload("people.xlsx.txt", "a\n") }

      expect(flash[:alert]).to eq("people.xlsx.txt is not a spreadsheet. Upload an .xls or .xlsx file.")
    end

    %w[.xlsx .xls].each do |extension|
      it "says a #{extension} file that is not a spreadsheet cannot be read, without reporting it as a bug" do
        allow(Rails.error).to receive(:report)
        expect { post "/staff_dashboard/import_excel", params: { file: raw_upload("people#{extension}", "text") } }
          .not_to change(LabSession, :count)

        expect(response).to redirect_to(staff_dashboard_index_path)
        expect(flash[:alert]).to eq(
          "The file could not be read as a spreadsheet. Check that it is a valid .xls or .xlsx file and upload it again."
        )
        expect(flash[:notice]).to be_nil
        expect(Rails.error).not_to have_received(:report)
      end
    end

    it "says a package of the right kind but with a broken workbook cannot be read, and reports it by class only" do
      package = Zip::OutputStream.write_buffer do |zip|
        zip.put_next_entry("xl/workbook.xml")
        zip.write("<not xml")
        zip.put_next_entry("[Content_Types].xml")
        zip.write("<a")
      end.string
      reports = []
      allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }

      expect { post "/staff_dashboard/import_excel", params: { file: raw_upload("people.xlsx", package) } }
        .not_to change(LabSession, :count)

      expect(flash[:alert]).to start_with("The file could not be read as a spreadsheet.")
      expect(reports.map { |error, _| [error.class, error.message] })
        .to eq([[StaffDashboardController::UnreadableSpreadsheet, "the upload could not be read (NoMethodError)"]])
      expect(reports.first.last)
        .to eq(handled: true, severity: :warning, context: { source: "staff_dashboard#import_excel" })
    end

    it "does not hide a bug while signing a listed user in: the error page is shown and no notice is set" do
      create(:user, :regular_user, username: "willfail")
      allow(LabSession).to receive(:create!).and_raise(NoMethodError, "undefined method 'x'")

      import([["willfail"]])

      expect(response).to have_http_status(:internal_server_error)
      expect(flash[:notice]).to be_nil
    end

    it "shows a reference and no exception text when signing in fails in the database" do
      create(:user, :regular_user, username: "willfail")
      allow(LabSession).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, "secret sql detail")
      allow(Rails.error).to receive(:report)

      import([["willfail"]])

      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:alert]).to match(/reference [0-9a-f]{8}/)
      expect(flash[:alert]).not_to include("secret sql detail")
      expect(flash[:notice]).to be_nil
      expect(Rails.error).to have_received(:report).with(
        kind_of(ActiveRecord::StatementInvalid),
        hash_including(handled: true, severity: :error, context: hash_including(source: "staff_dashboard#import_excel"))
      )
    end
  end

  it "is for staff only" do
    sign_in_as(:regular)

    post "/staff_dashboard/import_excel", params: { file: workbook([["anyone"]]) }

    expect(response).to redirect_to(root_path)
    expect(LabSession.count).to eq(0)
  end
end
