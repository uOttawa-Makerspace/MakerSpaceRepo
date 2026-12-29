require "rails_helper"

# Chunk 12: the "badge" surface of the training subsystem.
#
# What a badge is: a Certification of a training with has_badge=true. (The
# Credly integration was removed in chunk 20a.)
#
# BadgesController < DevelopmentProgramsController: sign-in required (any role,
# no dev-program membership needed) except #show, which is public.

RSpec.describe "Badges, licenses and the development-program pages",
  type: :request,
  mutant_expression: [
    "BadgesController*",
    "DevelopmentProgramsController*",
    "LicensesController*",
  ] do
  let(:skill) { create(:skill) }
  let(:training) { create(:training, name_en: "Laser EN", name_fr: "Laser FR", skill: skill, has_badge: true) }
  let(:session_record) { create(:training_session, training: training, level: "Intermediate") }
  let(:earner) { create(:user, :regular_user, name: "Ada Earner") }
  let!(:cert) { create(:certification, user: earner, training_session: session_record, training: training, level: "Intermediate") }

  before do
    OrderStatus.find_by!(name: "In progress")
  end

  describe "GET /badges (index) and /badges/search",
    mutant_expression: [
      "BadgesController#index",
      "BadgesController#search",
    ] do
    it "redirects a guest to login" do
      get badges_path
      expect(response).to redirect_to(login_path(back_to: "/badges"))
      get search_badges_path
      expect(response.location).to start_with("http://www.example.com/login")
    end

    it "shows an earner only their own certified, badge-enabled trainings" do
      other = create(:certification, user: create(:user, :regular_user, name: "Bob Other"), training_session: session_record, training: training)
      log_in!(earner)
      get badges_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Laser EN")
      expect(response.body).not_to include("Bob Other")
      expect(other).to be_persisted
    end

    it "lists a badge earned only through a proficient project, and finds it by training name" do
      project_training = create(:training, name_en: "Soldering EN", skill: skill, has_badge: true)
      granted = create(:certification, user: earner, training_session: nil, training: nil, level: "Beginner")
      create(:proficient_project_session, certification: granted, user: earner, level: "Beginner",
                                          proficient_project: create(:proficient_project, training: project_training))
      second_project_training = create(:training, name_en: "Sewing EN", skill: skill, has_badge: true)
      second = create(:certification, user: earner, training_session: nil, training: nil, level: "Advanced")
      create(:proficient_project_session, certification: second, user: earner, level: "Advanced",
                                          proficient_project: create(:proficient_project, training: second_project_training))
      press = create(:training, name_en: "Press EN", skill: skill, has_badge: true)
      create(:certification, user: earner, training_session: create(:training_session, training: press), training: press, level: "Beginner")
      log_in!(earner)
      get badges_path
      expect(response.body).to include("Soldering EN").and include("Laser EN").and include("Sewing EN").and include("Press EN")
      get search_badges_path(search: "soldering")
      expect(response.body).to include("Soldering EN")
      expect(response.body).not_to include("Laser EN")
    end

    it "reads the trainings of the listed badges in a constant number of queries" do
      add_earner = lambda do |project_only|
        user = create(:user, :regular_user)
        badge_training = create(:training, skill: skill, has_badge: true)
        if project_only
          granted = create(:certification, user: user, training_session: nil, training: nil, level: "Beginner")
          create(:proficient_project_session, certification: granted, user: user, level: "Beginner",
                                              proficient_project: create(:proficient_project, training: badge_training))
        else
          create(:certification, user: user, training_session: create(:training_session, training: badge_training),
                                 training: badge_training, level: "Beginner")
        end
      end
      2.times { |i| add_earner.call(i.odd?) }
      sign_in_as(:staff)
      get badges_path # warm up
      few = selects_on("trainings", "training_sessions", "proficient_projects", "proficient_project_sessions") { get badges_path }
      6.times { |i| add_earner.call(i.odd?) }
      many = selects_on("trainings", "training_sessions", "proficient_projects", "proficient_project_sessions") { get badges_path }

      expect(response).to have_http_status(:ok)
      expect(many.size).to eq(few.size)
    end

    it "hides trainings with has_badge=false" do
      training.update!(has_badge: false)
      log_in!(earner)
      get badges_path
      expect(response.body).not_to include("Laser EN")
    end

    %i[staff admin].each do |role|
      it "shows a #{role} every user's badges" do
        sign_in_as(role)
        get badges_path
        expect(response.body).to include("Ada Earner")
      end
    end

    it "search filters by training name or user name (staff view) and renders a bare partial" do
      create(:certification, user: create(:user, :regular_user, name: "Zed Welder"),
                             training_session: create(:training_session, training: create(:training, name_en: "Welding EN", has_badge: true)),
                             training: Training.find_by(name_en: "Welding EN"))
      sign_in_as(:staff)
      get search_badges_path(search: "welding")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Zed Welder")
      expect(response.body).not_to include("Ada Earner")
      expect(response.body).not_to include("<html")
    end

    it "search matches the username and the French training name regardless of case, listing badges by user id" do
      later = create(:user, :regular_user, name: "Quinn Second", username: "quinnsecond")
      create(:certification, user: later, training_session: session_record, training: training, level: "Intermediate")
      sign_in_as(:staff)
      get search_badges_path(search: "QUINNSECOND")
      expect(response.body).to include("Quinn Second")
      expect(response.body).not_to include("Ada Earner")
      get search_badges_path(search: "laser fr")
      expect(response.body.index("Ada Earner")).to be < response.body.index("Quinn Second")
    end

    it "search ignores accents and matches wildcard characters literally" do
      accented = create(:user, :regular_user, name: "Zoé 100% Sure", username: "zoesure")
      create(:certification, user: accented, training_session: session_record, training: training,
                             level: "Intermediate")
      sign_in_as(:staff)
      get search_badges_path(search: "zoe 100")
      expect(response.body).to include("Zoé 100% Sure")
      expect(response.body).not_to include("Ada Earner")
      get search_badges_path(search: "%")
      expect(response.body).to include("Zoé 100% Sure")
      expect(response.body).not_to include("Ada Earner")
    end

    it "answers js for format js" do
      log_in!(earner)
      get badges_path(format: :js), xhr: true
      expect(response).to have_http_status(:ok)
    end
  end

  describe "GET /badges/:id (show)", mutant_expression: "BadgesController#show" do
    # the badge page is public and keyed by the sequential certification id
    it "renders for a guest with the earner's name and the training" do
      get badge_path(cert)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Ada Earner").and include("Laser EN")
    end

    # The colour is chosen by the skill id (1 green, 2 orange, other blue). The id is stubbed: a factory skill's id
    # comes from a sequence that depends on what ran before, so it can legitimately be 1 or 2.
    { 1 => "#488b2c", 2 => "#dc4720", 3 => "#3f7ed1", 99 => "#3f7ed1" }.each do |skill_id, colour|
      it "uses the skill colour of the training's skill: skill #{skill_id} is #{colour}" do
        allow_any_instance_of(Training).to receive(:skill_id).and_return(skill_id)
        get badge_path(cert)
        expect(response.body).to include(colour)
      end
    end

    it "renders the badge svg without empty width or height attributes" do
      get badge_path(cert)
      svg = Nokogiri::HTML(response.body).at_css("svg[role=img]")
      expect(svg).to be_present
      expect(svg.attributes.keys).not_to include("width", "height")
      expect(svg["viewbox"]).to eq("0 0 100 100")
    end

    it "lists the training's skills tokens" do
      training.update!(list_of_skills_en: "Design,Safety")
      get badge_path(cert)
      expect(response.body).to include("Design").and include("Safety")
    end

    describe "language" do
      before do
        training.update!(list_of_skills_en: "Design, Safety", list_of_skills_fr: "Conception, Sécurité")
        Certification.unscoped.where(id: cert.id).update_all(created_at: Time.zone.local(2026, 11, 3, 12))
      end

      it "words the labels, the date and the skills in English" do
        get badge_path(cert, locale: "en")

        expect(response.body).to include("Badge Owner: Ada Earner", "on November 3rd, 2026", "Learn more", "Design", "Safety")
        expect(response.body).not_to include("Conception", "Titulaire")
      end

      it "words the labels, the date and the skills in French" do
        get badge_path(cert, locale: "fr")

        expect(response.body).to include("Titulaire du badge : Ada Earner", "le 3 novembre 2026", "En savoir plus", "Conception", "Sécurité")
        expect(response.body).not_to include("Badge Owner", "Safety", "Learn more")
      end

      it "shows the other language's skills when the current one has none" do
        training.update!(list_of_skills_fr: "")
        get badge_path(cert, locale: "fr")

        expect(response.body).to include("Design").and include("Safety")
      end
    end

    it "answers 404 for an unknown id" do
      get badge_path(0)
      expect(response).to have_http_status(:not_found)
    end

    describe "share token" do
      it "shows the badge at the token address" do
        get badge_path(cert.share_token)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Ada Earner").and include("Laser EN")
      end

      it "still shows the badge at the old numeric address" do
        get badge_path(cert.id)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Ada Earner")
      end

      it "answers 404 for an unknown token" do
        get badge_path("no-such-token_x")
        expect(response).to have_http_status(:not_found)
      end

      it "does not read a numeric key as a token" do
        Certification.unscoped.where(id: cert.id).update_all(share_token: "12345")
        get badge_path("12345")
        expect(response).to have_http_status(:not_found)
      end

      it "keeps a deleted user's badge admin-only at both addresses" do
        earner.update_columns(deleted: true)
        [cert.share_token, cert.id].each do |key|
          get badge_path(key)
          expect(response).to have_http_status(:not_found)
        end

        sign_in_as(:admin)
        [cert.share_token, cert.id].each do |key|
          get badge_path(key)
          expect(response).to have_http_status(:ok)
        end
      end

      it "puts the token in the LinkedIn button for the earner" do
        log_in!(earner)
        get badge_path(cert.share_token)
        expect(response.body).to include("certUrl=https://makerepo.com/badges/#{cert.share_token}&amp;certId=#{cert.share_token}")
                                   .or include("certUrl=https://makerepo.com/badges/#{cert.share_token}&certId=#{cert.share_token}")
        expect(response.body).not_to include("badges/#{cert.id}/")
      end
    end

    describe "links to the badge page" do

      it "uses the token on the earner's own pages and the home page" do
        log_in!(earner)
        [skills_development_programs_path, all_badges_development_programs_path, badges_path,
         user_path(earner.username), root_path].each do |path|
          get path
          expect(response.body).to include("/badges/#{cert.share_token}"), "#{path} has no token link"
          expect(response.body).not_to include("/badges/#{cert.id}\"")
        end
      end
    end

    describe "rate limit",
      mutant_expression: %w[AnswersThrottledPage* BadgesController#badge_throttled BadgesController#show] do
      def view(times, **opts)
        times.times { get badge_path(cert.share_token), **opts }
      end

      it "serves a visitor up to 30 views a minute, then answers 429 with the site's short page" do
        view(30)
        expect(response).to have_http_status(:ok)

        get badge_path(cert.share_token)
        expect(response).to have_http_status(:too_many_requests)
        expect(response.media_type).to eq("text/html")
        expect(Nokogiri::HTML(response.body).at_css("main h1").text).to eq("Too many requests")
        expect(response.body).to include("Please wait a few minutes and try again.")
      end

      it "gives that page in French" do
        view(31, params: { locale: "fr" })
        expect(response).to have_http_status(:too_many_requests)
        page = Nokogiri::HTML(response.body)
        expect(page.at_css("main h1").text).to eq("Trop de demandes")
        # the error pages' own layout: no site header around the message
        expect([page.at_css("title").text, page.css("nav").size]).to eq(["Trop de demandes", 0])
      end

      it "gives that page to a request that asks for a Turbo stream only" do
        view(31, params: { format: "turbo_stream" })
        expect(response).to have_http_status(:too_many_requests)
        expect(Nokogiri::HTML(response.body).at_css("main h1").text).to eq("Too many requests")
      end

      it "keeps the one plain line for a request that does not ask for a page" do
        view(31, headers: { "Accept" => "*/*" })
        expect(response).to have_http_status(:too_many_requests)
        expect(response.media_type).to eq("text/plain")
        expect(response.body).to eq("Too many requests, please try again later.")
      end

      it "counts old numeric addresses too" do
        30.times { get badge_path(cert.id) }
        get badge_path(cert.id)
        expect(response).to have_http_status(:too_many_requests)
      end

      it "counts each address separately" do
        view(30)
        get badge_path(cert.share_token), env: { "REMOTE_ADDR" => "203.0.113.9" }
        expect(response).to have_http_status(:ok)
      end

      it "stops a visitor at 300 views an hour, even at a gentle pace" do
        base = Time.zone.parse("2026-11-05 10:00")
        10.times do |n|
          travel_to(base + (n * 5).minutes) { 30.times { get badge_path(cert.share_token) } }
        end
        travel_to(base + 51.minutes) { get badge_path(cert.share_token) }
        expect(response).to have_http_status(:too_many_requests)
      end

      %i[staff admin].each do |role|
        it "does not limit a signed-in #{role}" do
          sign_in_as(role)
          view(35)
          expect(response).to have_http_status(:ok)
        end
      end
    end

    it "does not show an inactive (demoted) certification: the default scope hides it" do
      Certification.unscoped.where(id: cert.id).update_all(active: false)
      get badge_path(cert)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "licenses pages" do
    %i[licenses_cca_path licenses_ccasa_path licenses_ccand_path licenses_ccanc_path licenses_ancsa_path licenses_ancnd_path].each do |helper|
      it "#{helper} is public and renders in the license layout" do
        get public_send(helper)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe "GET /development_programs/skills and /all_badges",
    mutant_expression: [
      "DevelopmentProgramsController#skills",
      "DevelopmentProgramsController#all_badges",
    ] do
    it "redirects a guest to login" do
      get skills_development_programs_path
      expect(response.location).to start_with("http://www.example.com/login")
      get all_badges_development_programs_path
      expect(response.location).to start_with("http://www.example.com/login")
    end

    it "lists trainings the user still has to take on all_badges, splitting earned ones by skill id" do
      remaining = create(:training, name_en: "Still to do EN")
      log_in!(earner)
      get all_badges_development_programs_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(remaining.name_en)
    end

    it "renders skills for a signed-in user without certifications" do
      log_in!(create(:user, :regular_user))
      get skills_development_programs_path
      expect(response).to have_http_status(:ok)
    end

    it "renders for a user who holds a certification, showing the badge" do
      log_in!(earner)
      get skills_development_programs_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Laser EN")
    end

    { "en" => "No trainings for this skill yet.",
      "fr" => "Aucune formation pour cette compétence pour le moment." }.each do |locale, message|
      it "says in #{locale} that a skill without trainings has none, and only for that skill" do
        empty = create(:skill)
        log_in!(earner)

        get skills_development_programs_path(locale: locale)

        page = Nokogiri::HTML(response.body)
        expect(page.at_css("#panel-#{empty.id}").text.strip).to eq(message)
        expect(page.at_css("#panel-#{skill.id}").text).not_to include(message)
      end
    end
  end

  describe "POST /development_programs/join_development_program",
    mutant_expression: "DevelopmentProgramsController#join_development_program" do
    it "a GET (e.g. a cross-site link) does not join: there is no GET route" do
      user = log_in!(create(:user, :regular_user))
      get "/development_programs/join_development_program"
      expect(response).to have_http_status(:not_found)
      expect(user.programs.count).to eq(0)
    end

    it "sends a guest to the login page and creates no membership" do
      expect { post join_development_program_development_programs_path }.not_to change(Program, :count)
      expect(response.location).to start_with("http://www.example.com/login")
    end

    it "joins the program and redirects with a notice" do
      user = log_in!(create(:user, :regular_user))
      expect { post join_development_program_development_programs_path }.to change { user.programs.count }.by(1)
      expect(response).to redirect_to(development_programs_path)
      expect(flash[:notice]).to eq("You've joined the Development Program")
    end

    it "joining twice is a no-op with the already-joined alert" do
      user = log_in!(create(:user, :regular_user))
      post join_development_program_development_programs_path
      expect { post join_development_program_development_programs_path }.not_to change(Program, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You already joined the Program. You can already access it!")
      expect(user.dev_program?).to be(true)
    end
  end
end
