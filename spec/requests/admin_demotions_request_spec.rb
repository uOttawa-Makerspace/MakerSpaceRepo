# frozen_string_literal: true

require "rails_helper"

# The list of demoted certifications says which training each one was for, at which level and from which trainer,
# whether it was earned in a training session or through a proficient project.
RSpec.describe "Admin demotions list",
               :aggregate_failures,
               type: :request,
               mutant_expression: ["Admin::CertificationsController#demotions", "Certification.filter_by_attribute"] do
  let(:admin) { create(:user, :admin, name: "Ada Admin") }
  let(:trainer) { create(:user, :staff, name: "Tina Trainer") }
  let(:laser) { create(:training, name_en: "Laser", name_fr: "Découpe") }
  let(:sewing) { create(:training, name_en: "Sewing", name_fr: "Couture") }
  let(:laser_session) { create(:training_session, user: trainer, training: laser, level: "Intermediate") }

  before { log_in!(admin) }

  def demoted(name, on: "2026-03-10", **attributes)
    level = attributes[:training_session]&.level || "Beginner"
    user = create(:user, :regular_user, name: name)
    Certification.create!(user: user, level: level, **attributes).tap do |certification|
      certification.deactivate(admin, "Unsafe")
      certification.update_columns(created_at: Time.zone.parse("2026-02-01 12:00"),
                                   updated_at: Time.zone.parse("#{on} 12:00"))
    end
  end

  def demoted_from_project(name)
    demoted(name, level: "Advanced").tap { |certification| approve_project(certification) }
  end

  def approve_project(certification)
    create(:proficient_project_session, certification: certification, user: trainer, level: "Advanced",
                                        proficient_project: create(:proficient_project, training: sewing))
  end

  # What each row says, without its two buttons.
  def rows
    Nokogiri::HTML(response.body).css("#table-js-demotions tbody tr").map do |row|
      row.css("td")[0..-2].map { |cell| cell.text.squish }
    end
  end

  def links_of_the_training_column
    Nokogiri::HTML(response.body).css("#table-js-demotions tbody td:nth-child(2) a").map { |a| [a.text, a["href"]] }
  end

  it "names the training, level and trainer of a certification earned in a session, with a link to the session" do
    demoted("Ben Learner", training_session: laser_session)

    get demotions_admin_certifications_path

    expect(rows).to eq([["Ben Learner", "Laser 🦩 Intermediate", "Tina Trainer", "February 01, 2026",
                         "March 10, 2026", "Unsafe", "Ada Admin"]])
    expect(links_of_the_training_column).to eq([["Laser", staff_training_session_path(laser_session)]])
  end

  it "names them for a certification earned through a project, with a link to the project's approval" do
    certification = demoted_from_project("Cam Maker")

    get demotions_admin_certifications_path

    expect(rows).to eq([["Cam Maker", "Sewing 🦅 Advanced", "Tina Trainer", "February 01, 2026",
                         "March 10, 2026", "Unsafe", "Ada Admin"]])
    approval = certification.reload.proficient_project_session
    expect(links_of_the_training_column).to eq([["Sewing", staff_proficient_project_session_path(approval)]])
  end

  it "still names a trainer whose account was deleted, and says so" do
    demoted("Ben Learner", training_session: laser_session)
    demoted_from_project("Cam Maker")
    trainer.soft_delete!

    get demotions_admin_certifications_path

    expect(rows.map { |row| row[2] }).to eq(["Tina Trainer (deleted account)"] * 2)
  end

  def user_links(column)
    Nokogiri::HTML(response.body).css("#table-js-demotions tbody td:nth-child(#{column}) a").map { |a| a["href"] }
  end

  it "links a live earner and the live admin who demoted them" do
    certification = demoted("Ben Learner", training_session: laser_session)

    get demotions_admin_certifications_path

    expect([user_links(1), user_links(7)])
      .to eq([[user_path(certification.user.username)], [user_path(admin.username)]])
  end

  it "marks a deleted earner and a deleted demoting admin, without a profile link" do
    certification = demoted("Ben Learner", training_session: laser_session)
    other_admin = create(:user, :admin, name: "Olga Other")
    certification.update_columns(demotion_staff_id: other_admin.id)
    certification.user.soft_delete!
    other_admin.soft_delete!

    get demotions_admin_certifications_path

    expect(rows.map { |row| row.values_at(0, 6) })
      .to eq([["Ben Learner (deleted account)", "Olga Other (deleted account)"]])
    expect(user_links(1) + user_links(7)).to be_empty
  end

  it "still lists a certification that has no user" do
    demoted("Ben Learner", training_session: laser_session).update_columns(user_id: nil)

    get demotions_admin_certifications_path

    expect(response).to have_http_status(:ok)
    expect(rows.map { |row| row[0] }).to eq([""])
  end

  it "leaves the training and trainer empty for an old certification that has neither a session nor a project" do
    demoted("Dee Old")

    get demotions_admin_certifications_path

    expect(rows).to eq([["Dee Old", "", "", "February 01, 2026", "March 10, 2026", "Unsafe", "Ada Admin"]])
  end

  it "shows the level and trainer of a project certification whose project names no training, or is missing" do
    approvals = ["Cam Maker", "Eve Early"].map { |name| demoted_from_project(name).reload.proficient_project_session }
    approvals.first.proficient_project.update_columns(training_id: nil)
    approvals.last.update_columns(proficient_project_id: nil)

    get demotions_admin_certifications_path

    expect(rows.map { |row| row.first(3) }).to contain_exactly(["Cam Maker", "🦅 Advanced", "Tina Trainer"],
                                                               ["Eve Early", "🦅 Advanced", "Tina Trainer"])
    expect(links_of_the_training_column).to be_empty
  end

  it "lists the latest demotion first" do
    demoted("Second", on: "2026-03-11", training_session: laser_session)
    demoted("Third", on: "2026-03-10", training_session: laser_session)
    demoted("First", on: "2026-03-12", training_session: laser_session)

    get demotions_admin_certifications_path

    expect(rows.map(&:first)).to eq(%w[First Second Third])
  end

  it "finds both kinds by the training's name in either language" do
    demoted("Ben Learner", training_session: laser_session)
    demoted_from_project("Cam Maker")

    found = %w[laser découpe sewing couture].index_with do |search|
      get demotions_admin_certifications_path(search: search)
      rows.map(&:first)
    end

    expect(found).to eq("laser" => ["Ben Learner"], "découpe" => ["Ben Learner"],
                        "sewing" => ["Cam Maker"], "couture" => ["Cam Maker"])
  end

  it "finds a certification once when its project was approved a second time" do
    approve_project(demoted_from_project("Cam Maker"))

    get demotions_admin_certifications_path(search: "sewing")

    expect(rows.map(&:first)).to eq(["Cam Maker"])
    expect(Certification.filter_by_attribute("sewing").count).to eq(1)
  end

  it "names the training in French on the French page" do
    demoted("Ben Learner", training_session: laser_session)

    get demotions_admin_certifications_path(locale: :fr)

    expect(links_of_the_training_column.map(&:first)).to eq(["Découpe"])
  end

  describe "demoting and restoring",
           mutant_expression: [
             "Admin::CertificationsController#update",
             "Certification#restore_refusal",
             "Certification#flag_message_without_demotion"
           ] do
    let(:learner) { create(:user, :regular_user) }

    def update_certification(certification, params, **options)
      patch admin_certification_path(certification, **options), params: { certification: params }
      Certification.unscoped.find(certification.id)
    end

    it "takes the flag away in either language, whichever the certification was demoted in" do
      %i[en fr].product(%i[en fr]).each do |demoted_in, restored_in|
        certification = Certification.create!(user: learner, training_session: laser_session, level: "Intermediate")
        update_certification(certification, { active: "false", demotion_reason: "Unsafe" }, locale: demoted_in)
        expect(learner.reload.flag_message).to include(demoted_in == :fr ? "Découpe" : "Laser")

        restored = update_certification(certification, { active: "true", demotion_reason: "" }, locale: restored_in)

        expect(restored.active).to be(true)
        expect(learner.reload).to have_attributes(flagged: false, flag_message: "")
        restored.destroy!
      end
    end

    it "takes only its own sentence away when two demotions share the training and the reason" do
      demotions = Array.new(2) do
        Certification.create!(user: learner, training_session: laser_session, level: "Intermediate")
      end
      demotions.each { |cert| update_certification(cert, { active: "false", demotion_reason: "Unsafe" }) }
      expect(learner.reload.flag_message).to eq("; This user was demoted in 'Laser' because 'Unsafe'" * 2)

      update_certification(demotions.first, { active: "true", demotion_reason: "" })

      expect(learner.reload).to have_attributes(flagged: true,
                                                flag_message: "; This user was demoted in 'Laser' because 'Unsafe'")
    end

    it "writes one sentence for a demotion sent twice, and replaces it when the reason changes" do
      learner.update_columns(flagged: true, flag_message: "Owes a key")
      certification = Certification.create!(user: learner, training_session: laser_session, level: "Intermediate")
      messages = ["Unsafe", "Unsafe", "No goggles"].map do |reason|
        update_certification(certification, { active: "false", demotion_reason: reason })
        learner.reload.flag_message
      end

      expect(messages).to eq(["Owes a key; This user was demoted in 'Laser' because 'Unsafe'"] * 2 +
                             ["Owes a key; This user was demoted in 'Laser' because 'No goggles'"])
    end

    it "refuses a certification that names no training, and changes neither it nor the member's flag" do
      certifications = [demoted("Dee Old"), demoted_from_project("Cam Maker")]
      certifications.last.reload.proficient_project_session.proficient_project.update_columns(training_id: nil)

      certifications.each do |certification|
        certification.user.update_columns(flagged: true, flag_message: "Owes a key")
        kept = update_certification(certification, { active: "true", demotion_reason: "" })

        expect(response).to redirect_to(demotions_admin_certifications_path)
        expect(flash[:alert]).to eq("The certification was not restored: nothing says which training it was for.")
        expect(kept).to have_attributes(active: false, demotion_reason: "Unsafe", demotion_staff: admin)
        expect(kept.user).to have_attributes(flagged: true, flag_message: "Owes a key")
      end
    end
  end
end
