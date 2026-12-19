require "rails_helper"

# Chunk 12 characterization of the exam flow: ExamsController (index, show,
# create_from_training, create_for_single_user, finish_exam, destroy),
# ExamResponsesController#create and the certification awarded on a pass.
#
# ExamsController < SessionsController: #index and #show send a guest to
# the sign-in page (show is then gated by `grant_access`: owner or staff/admin).
# finish_exam (POST) is owner-only, create_from_training / create_for_single_user
# (POST) are for the session's trainer or an admin, destroy is admin-only.
# Graded or expired exams reject answers and
# finishing.
# ExamResponsesController only lets the exam's owner answer.
#
# Pass rule: score = round(correct_responses * 100.0 / exam_questions) >= 68
# (Exam::SCORE_TO_PASS). Unanswered questions count as wrong. A failed exam
# triggers ONE automatic retake (max 2 exams per user and training session).

RSpec.describe "Exams", type: :request, mutant_expression: ["ExamsController*", "ExamResponsesController*"] do
  include ActiveJob::TestHelper

  let(:fixture) { build_exam_fixture }
  let(:student) { fixture[:user] }
  let(:session_record) { fixture[:session] }

  before { ActionMailer::Base.deliveries.clear }

  def new_exam(user: student, status: Exam::STATUS[:not_started], questions: fixture[:questions])
    create(:exam, user: user, training_session: session_record, status: status,
                  category: fixture[:training].name_en).tap do |exam|
      questions.each { |q| ExamQuestion.create!(exam: exam, question: q[:question]) }
    end
  end

  def attach_image(question)
    question.images.attach(io: File.open(Rails.root.join("spec/support/assets/test.png")), filename: "test.png", content_type: "image/png")
  end

  def add_question_with_image
    question = create(:question, level: "Beginner")
    fixture[:training].questions << question
    Answer.create!(question: question, correct: true, description: "right #{question.id}")
    3.times { |i| Answer.create!(question: question, correct: false, description: "wrong #{i}") }
    attach_image(question)
    { question: question }
  end

  def answer!(exam, entry, correct: true)
    answer = correct ? entry[:correct] : entry[:wrongs].first
    post exam_responses_path(format: :js), params: { exam_id: exam.id, answer_id: answer.id }
    answer
  end

  def finish(exam)
    post finish_exam_exams_path(exam_id: exam.id)
  end

  # ------------------------------------------------------------------- index

  describe "GET /exams", mutant_expression: "ExamsController#index" do
    it "sends a guest to the login page" do
      new_exam
      get exams_path
      expect(response.location).to start_with("http://www.example.com/login")
    end

    it "lists only the signed-in user's own exams with Start/Resume links" do
      mine = new_exam
      resumed = new_exam(status: Exam::STATUS[:incomplete])
      new_exam(user: create(:user, :regular_user))
      log_in!(student)
      get exams_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(exam_path(mine.id)).and include(exam_path(resumed.id))
      expect(response.body.scan("Start Exam").size).to eq(1)
      expect(response.body.scan("Resume Exam").size).to eq(1)
    end

    # an expired exam cannot be started or resumed, so it says Expired
    it "reads each exam's training in a constant number of queries" do
      2.times { new_exam }
      log_in!(student)
      get exams_path # warm up
      tables = %w[trainings training_sessions]
      few = selects_on(*tables) { get exams_path }
      3.times { new_exam }
      many = selects_on(*tables) { get exams_path }

      expect(response.body.scan("Start Exam").size).to eq(5)
      expect(many.size).to eq(few.size)
    end

    it "shows Expired instead of Start/Resume for expired ungraded exams, and keeps graded ones as they are" do
      new_exam.update!(expired_at: 1.hour.ago)
      new_exam(status: Exam::STATUS[:incomplete]).update!(expired_at: 1.hour.ago)
      create(:exam, user: student, training_session: session_record, status: Exam::STATUS[:failed],
                    score: 10, expired_at: 1.hour.ago)
      log_in!(student)
      get exams_path
      expect(response.body).not_to include("Start Exam")
      expect(response.body).not_to include("Resume Exam")
      expect(response.body.scan("Expired").size).to eq(4) # status + action, for two exams
      expect(response.body).to include("Failed")
    end

    it "does not list other users' exams even to an admin, but offers the admin a Delete button" do
      admin = sign_in_as(:admin)
      mine = create(:exam, user: admin, training_session: session_record)
      new_exam
      get exams_path
      expect(response.body).to include(exam_path(mine.id))
      expect(response.body).not_to include(exam_path(Exam.where(user: student).first.id))
      expect(response.body).to include("Delete")
    end

    it "shows score and NA actions for finished exams and no Delete button to non-admins" do
      create(:exam, user: student, training_session: session_record, status: Exam::STATUS[:passed], score: 90)
      log_in!(student)
      get exams_path
      expect(response.body).to include("Passed").and include("90")
      expect(response.body).not_to include("Start Exam")
      expect(response.body).not_to include("Delete")
    end
  end

  # -------------------------------------------------------------------- show

  describe "GET /exams/:id", mutant_expression: "ExamsController#show" do
    let!(:exam) { new_exam }

    it "sends a guest to the sign-in page, remembering the exam" do
      get exam_path(exam)
      expect(response).to redirect_to(login_path(back_to: exam_path(exam)))
      expect(exam.reload.status).to eq("not started")
    end

    it "bounces another regular user" do
      sign_in_as(:regular)
      get exam_path(exam)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You cannot access this area.")
    end

    it "renders the questions to the owner and flips the status to incomplete" do
      log_in!(student)
      get exam_path(exam)
      expect(response).to have_http_status(:ok)
      expect(exam.reload.status).to eq("incomplete")
      fixture[:questions].each do |q|
        expect(response.body).to include(q[:question].description.to_s.truncate(20, omission: "")[0, 10])
        expect(response.body).to include("examResponse(#{exam.id}, #{q[:correct].id})")
      end
      expect(response.body).to match(/<form[^>]*method="post"[^>]*action="#{Regexp.escape(finish_exam_exams_path(exam_id: exam.id))}"/)
    end

    it "reads the answers, their text and the images of the questions in a constant number of queries" do
      log_in!(student)
      tables = %w[answers action_text_rich_texts active_storage_attachments active_storage_blobs]
      fixture[:questions].each { |entry| attach_image(entry[:question]) }
      get exam_path(exam) # warm up
      few = selects_on(*tables) { get exam_path(exam) }
      more = Array.new(3) { add_question_with_image }
      bigger = new_exam(questions: fixture[:questions] + more)
      many = selects_on(*tables) { get exam_path(bigger) }

      expect(response).to have_http_status(:ok)
      expect(response.body.scan("examResponse(").size).to eq(6 * 4)
      expect(many.size).to eq(few.size)
    end

    it "reads the owner's recorded answers in a constant number of queries" do
      log_in!(student)
      record_answers = lambda do |taken|
        taken.exam_questions.includes(question: :answers).each do |eq|
          ExamResponse.create!(exam_question: eq, answer: eq.question.answers.first)
        end
      end
      record_answers.call(exam)
      get exam_path(exam) # warm up
      few = selects_on("exam_responses") { get exam_path(exam) }
      bigger = new_exam(questions: fixture[:questions] + Array.new(3) { add_question_with_image })
      record_answers.call(bigger)
      many = selects_on("exam_responses") { get exam_path(bigger) }

      expect(response).to have_http_status(:ok)
      expect(response.body.scan("checked=true").size).to eq(6)
      expect(many.size).to eq(few.size)
    end

    it "never marks which answer is correct in the page (no answer leakage)" do
      log_in!(student)
      get exam_path(exam)
      main = response.body[/<section class="container">.*<\/section>/m]
      expect(main).not_to match(/correct/i)
      expect(main).to include("Question 1").and include("Question 3")
    end

    it "shows the owner's earlier answer as checked" do
      log_in!(student)
      chosen = answer!(exam, fixture[:questions].first, correct: false)
      get exam_path(exam)
      expect(response.body).to match(/id=#{chosen.id} value=#{chosen.id} onclick="examResponse\(#{exam.id}, #{chosen.id}\)" checked=true/)
    end

    %i[staff admin].each do |role|
      # only the owner's first visit starts the exam; staff/admin just look at it
      it "lets #{role} open the student's exam without starting it" do
        sign_in_as(role)
        get exam_path(exam)
        expect(response).to have_http_status(:ok)
        expect(exam.reload.status).to eq("not started")
      end
    end

    # the Finish button is for the owner only; staff reviewers can still
    # look at an exam that expired, read-only
    it "shows the Finish button to the owner only" do
      log_in!(student)
      get exam_path(exam)
      expect(response.body).to include("Finish Exam")
    end

    it "leaves the owner's answer radios enabled" do
      log_in!(student)
      get exam_path(exam)
      inputs = response.body.scan(/<input [^>]*type="radio"[^>]*>/)
      expect(inputs.size).to be > 0
      expect(inputs.grep(/disabled/)).to be_empty
    end

    %i[staff admin].each do |role|
      it "shows #{role} the student's exam without a Finish button" do
        sign_in_as(role)
        get exam_path(exam)
        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include("Finish Exam")
      end

      it "lets #{role} read an expired ungraded exam without changing it" do
        exam.update!(expired_at: 1.minute.ago)
        sign_in_as(role)
        get exam_path(exam)
        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include("Finish Exam")
        expect(exam.reload.status).to eq("not started")
      end

      # the answer inputs are read-only for a reviewer
      it "renders the answer radios disabled for #{role}, with and without a saved answer" do
        ExamResponse.create!(exam_question: exam.exam_questions.first,
                             answer: fixture[:questions].first[:correct], correct: true)
        sign_in_as(role)
        get exam_path(exam)
        inputs = response.body.scan(/<input [^>]*type="radio"[^>]*>/)
        expect(inputs.size).to be > 0
        expect(inputs).to all(include("disabled"))
        expect(inputs.grep(/checked=true/)).not_to be_empty
      end

      it "still redirects #{role} away from a graded exam" do
        exam.update!(status: Exam::STATUS[:failed])
        sign_in_as(role)
        get exam_path(exam)
        expect(response).to redirect_to(exams_path)
      end
    end

    # expiry is enforced on show
    it "redirects the owner to the exam list when the exam has expired, without starting it" do
      exam.update!(expired_at: 1.minute.ago)
      log_in!(student)
      get exam_path(exam)
      expect(response).to redirect_to(exams_path)
      expect(flash[:alert]).to eq("This exam has expired.")
      expect(exam.reload.status).to eq("not started")
    end

    it "redirects to the exam list once the exam is passed or failed" do
      log_in!(student)
      %w[passed failed].each do |status|
        exam.update!(status: status)
        get exam_path(exam)
        expect(response).to redirect_to(exams_path)
        expect(flash[:alert]).to eq("You cannot access an exam after being finished.")
      end
    end

    it "lets the owner resume an incomplete exam" do
      exam.update!(status: Exam::STATUS[:incomplete])
      log_in!(student)
      get exam_path(exam)
      expect(response).to have_http_status(:ok)
    end

    it "bounces a regular user on an unknown id, answers 404 to staff" do
      sign_in_as(:regular)
      get exam_path(0)
      expect(response).to redirect_to(root_path)
      sign_in_as(:staff)
      get exam_path(0)
      expect(response).to have_http_status(:not_found)
    end
  end

  # ----------------------------------------------------------- exam_responses

  describe "POST /exam_responses", mutant_expression: "ExamResponsesController#create" do
    let!(:exam) { new_exam }
    let(:entry) { fixture[:questions].first }

    def post_answer(answer, exam_id: exam.id, format: :js)
      post exam_responses_path(format: format), params: { exam_id: exam_id, answer_id: answer.id }
    end

    it "refuses a guest: alert + redirect to root, nothing stored" do
      expect { post_answer(entry[:correct]) }.not_to change(ExamResponse, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Do not try this")
    end

    it "refuses another user, even an admin" do
      sign_in_as(:admin)
      expect { post_answer(entry[:correct]) }.not_to change(ExamResponse, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Do not try this")
    end

    it "stores the owner's answer with correct copied from the answer (204)" do
      log_in!(student)
      expect { post_answer(entry[:correct]) }.to change(ExamResponse, :count).by(1)
      expect(response).to have_http_status(:no_content)
      stored = ExamResponse.last
      expect(stored.answer).to eq(entry[:correct])
      expect(stored.correct).to be(true)
      expect(stored.exam).to eq(exam)
    end

    it "stores a wrong answer as correct=false" do
      log_in!(student)
      post_answer(entry[:wrongs].first)
      expect(ExamResponse.last.correct).to be(false)
    end

    it "updates the existing response when the owner changes their answer" do
      log_in!(student)
      post_answer(entry[:wrongs].first)
      expect { post_answer(entry[:correct]) }.not_to change(ExamResponse, :count)
      expect(ExamResponse.last.correct).to be(true)
    end

    it "answers 404 for an unknown exam" do
      log_in!(student)
      post exam_responses_path(format: :js), params: { exam_id: 0, answer_id: entry[:correct].id }
      expect(response).to have_http_status(:not_found)
    end

    it "answers 404 for an unknown answer after the ownership check" do
      log_in!(student)
      post exam_responses_path(format: :js), params: { exam_id: exam.id, answer_id: 0 }
      expect(response).to have_http_status(:not_found)
    end

    it "answers 404 and stores nothing when the answer belongs to a question that is not in the exam" do
      log_in!(student)
      stranger = create(:question)
      foreign = Answer.create!(question: stranger, correct: true, description: "foreign")
      expect { post_answer(foreign) }.not_to change(ExamResponse, :count)
      expect(response).to have_http_status(:not_found)
    end

    it "stores the answer and answers 204 whatever the request format" do
      log_in!(student)
      expect { post_answer(entry[:correct], format: :html) }.to change(ExamResponse, :count).by(1)
      expect(response).to have_http_status(:no_content)
    end

    # answers are rejected (403) once the exam is graded
    %w[passed failed].each do |status|
      it "rejects and does not rewrite answers on a #{status} exam" do
        log_in!(student)
        post_answer(entry[:wrongs].first)
        exam.update!(status: status, score: 0)
        expect { post_answer(entry[:correct]) }.not_to change(ExamResponse, :count)
        expect(response).to have_http_status(:forbidden)
        expect(ExamResponse.last.correct).to be(false)
      end
    end

    # answers are rejected (403) once the exam has expired
    it "rejects answers on an expired exam" do
      log_in!(student)
      exam.update!(expired_at: 1.minute.ago)
      expect { post_answer(entry[:correct]) }.not_to change(ExamResponse, :count)
      expect(response).to have_http_status(:forbidden)
    end
  end

  # -------------------------------------------------------------- finish_exam

  describe "POST /exams/finish_exam: scoring and certification", mutant_expression: "ExamsController#finish_exam" do
    let(:fixture) { build_exam_fixture(level: "Intermediate") }

    before { log_in!(student) }

    def answer_all(exam, correct_count:)
      fixture[:questions].each_with_index do |entry, i|
        answer!(exam, entry, correct: i < correct_count)
      end
    end

    it "passes at 100 %: status passed, score stored, certification at the session level, email, notice" do
      exam = new_exam
      log_in!(student)
      answer_all(exam, correct_count: 3)
      expect { perform_enqueued_jobs { finish(exam) } }.to change(Certification, :count).by(1)
      expect(response).to redirect_to(exams_path)
      expect(flash[:notice]).to eq("Score: 100. You passed the exam.")
      exam.reload
      expect(exam.status).to eq("passed")
      expect(exam.score).to eq(100)
      cert = Certification.last
      expect([cert.user, cert.training_session, cert.level]).to eq([student, session_record, "Intermediate"])
      expect(cert.training).to eq(fixture[:training])
      expect(deliveries.map { |m| [m.to, m.subject] }).to eq([[[student.email], "You finished your exam"]])
    end

    context "at the Advanced level" do
      let(:fixture) { build_exam_fixture(level: "Advanced") }

      it "an Advanced pass shows the Advanced certification on the trainee's profile" do
        exam = new_exam
        log_in!(student)
        answer_all(exam, correct_count: 3)
        expect { finish(exam) }.to change(Certification, :count).by(1)
        cert = Certification.last
        expect([cert.user, cert.training_session, cert.level]).to eq([student, session_record, "Advanced"])
        get user_path(student.username)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(fixture[:training].localized_name)
        expect(response.body).to include("/badges/#{cert.share_token}")
      end
    end

    it "fails at 67 % (2 of 3): status failed, no certification, one retake exam is created" do
      exam = new_exam
      log_in!(student)
      answer_all(exam, correct_count: 2)
      expect { finish(exam) }.to change(Exam, :count).by(1).and change(Certification, :count).by(0)
      expect(flash[:notice]).to eq("Score: 67. You failed the exam.")
      expect(exam.reload.status).to eq("failed")
      expect(exam.score).to eq(67)
      retake = Exam.order(:id).last
      expect(retake.user).to eq(student)
      expect(retake.training_session).to eq(session_record)
      expect(retake.status).to eq("not started")
      expect(retake.category).to eq(fixture[:training].name_en)
      # The app sets expired_at = DateTime.now + 3.days (a fixed 72 h); 3.days.from_now counts
      # Toronto calendar days and is 71/73 h across a DST change, so compare with the app's formula.
      expect(retake.expired_at).to be_within(1.minute).of(DateTime.now + 3.days)
      expect(retake.exam_questions.count).to eq($n_exams_question)
    end

    it "delivers the finishing email also on a fail (recipient + subject)" do
      exam = new_exam
      log_in!(student)
      perform_enqueued_jobs { finish(exam) }
      expect(deliveries.map { |m| [m.to, m.subject] }).to eq([[[student.email], "You finished your exam"]])
    end

    it "counts unanswered questions as wrong (nothing answered scores 0)" do
      exam = new_exam
      finish(exam)
      expect(exam.reload.score).to eq(0)
      expect(exam.status).to eq("failed")
    end

    describe "the 68 % threshold with 25 questions" do
      let(:exam) do
        create(:exam, user: student, training_session: session_record).tap do |e|
          25.times do
            q = create(:question)
            ExamQuestion.create!(exam: e, question: q)
          end
        end
      end

      def respond!(correct_count)
        exam.exam_questions.order(:id).each_with_index do |eq, i|
          next if i >= correct_count

          ExamResponse.create!(exam_question: eq, correct: true)
        end
      end

      it "passes with 17 correct (exactly 68)" do
        respond!(17)
        expect { finish(exam) }.to change(Certification, :count).by(1)
        expect(exam.reload).to have_attributes(score: 68, status: "passed")
      end

      it "fails with 16 correct (64)" do
        respond!(16)
        expect { finish(exam) }.not_to change(Certification, :count)
        expect(exam.reload).to have_attributes(score: 64, status: "failed")
      end
    end

    it "rounds half up: 2 of 3 scores 67 and 5 of 8 scores 63 (0.625 -> 63)" do
      expect((2 * 100.0 / 3).round).to eq(67)
      expect((5 * 100.0 / 8).round).to eq(63)
    end

    it "gives at most one retake: the second failed exam creates no third exam" do
      exam = new_exam
      finish(exam)
      retake = Exam.order(:id).last
      expect { finish(retake) }.not_to change(Exam, :count)
      expect(retake.reload.status).to eq("failed")
      expect(Exam.where(user: student, training_session: session_record).count).to eq(2)
    end

    it "fails the last attempt with no retake and says no more attempts are available, in the notice and the mail" do
      new_exam(status: Exam::STATUS[:failed])
      last = new_exam
      expect { perform_enqueued_jobs { finish(last) } }.not_to change(Exam, :count)
      expect(flash[:notice]).to eq("Score: 0. You failed the exam. You have used all your attempts, so no more " \
                                   "attempts are available. Contact the Makerspace staff if you want to try again.")
      expect(last.reload.status).to eq("failed")
      expect(deliveries.map(&:to)).to eq([[student.email]])
      body = CGI.unescapeHTML(deliveries.first.body.decoded)
      expect(body).to include("You failed the exam.", "You have used all your attempts at this exam, so no more " \
                                                      "attempts are available. Contact the Makerspace staff")
      expect(body).not_to include("try one more time")
      expect(body).not_to include("for new exams")
    end

    it "passing the retake awards the certification" do
      exam = new_exam
      finish(exam)
      retake = Exam.order(:id).last
      log_in!(student)
      fixture[:questions].each { |entry| answer!(retake, entry) }
      expect { finish(retake) }.to change(Certification, :count).by(1)
      expect(retake.reload.status).to eq("passed")
    end

    it "does not email staff (exam_results_staff is commented out)" do
      exam = new_exam
      perform_enqueued_jobs { finish(exam) }
      expect(deliveries.map(&:to).flatten).to eq([student.email])
    end

    # finish_exam is a POST that needs the exam's owner
    it "makes a guest sign in and finalizes nothing" do
      exam = new_exam
      get logout_path
      perform_enqueued_jobs { post finish_exam_exams_path(exam_id: exam.id) }
      expect(response).to redirect_to(login_path)
      expect(exam.reload.status).to eq("not started")
      expect(Exam.where(user: student).count).to eq(1)
      expect(deliveries).to be_empty
    end

    it "does not let a GET finish the exam anymore" do
      exam = new_exam
      log_in!(student)
      get finish_exam_exams_path(exam_id: exam.id)
      expect(response).to redirect_to(root_path) # routed to exams#show with id "finish_exam"
      expect(exam.reload.status).to eq("not started")
    end

    %i[regular staff admin].each do |role|
      it "does not let a #{role} who is not the owner finish the student's exam" do
        exam = new_exam
        sign_in_as(role)
        expect { perform_enqueued_jobs { post finish_exam_exams_path(exam_id: exam.id) } }
          .not_to change(Certification, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You cannot access this area.")
        expect(exam.reload.status).to eq("not started")
        expect(Exam.where(user: student).count).to eq(1)
        expect(deliveries).to be_empty
      end
    end

    it "lets the owner finalize their own exam, consuming the attempt and emailing them" do
      exam = new_exam
      perform_enqueued_jobs { finish(exam) }
      expect(response).to redirect_to(exams_path)
      expect(exam.reload.status).to eq("failed")
      expect(Exam.where(user: student).count).to eq(2)
      expect(deliveries.map(&:to).flatten).to eq([student.email])
    end

    # a graded exam cannot be finished again, so no second certification and no pass-by-rewriting
    it "rejects finishing a passed exam again: no second certification" do
      exam = new_exam
      log_in!(student)
      answer_all(exam, correct_count: 3)
      finish(exam)
      expect { finish(exam) }.not_to change(Certification, :count)
      expect(response).to redirect_to(exams_path)
      expect(flash[:alert]).to eq("You cannot finish an exam that is already finished.")
      expect(Certification.where(user: student, training_session: session_record).count).to eq(1)
    end

    it "finishing twice certifies once, mails once and creates no retake" do
      exam = new_exam
      log_in!(student)
      answer_all(exam, correct_count: 3)
      expect { perform_enqueued_jobs { 2.times { finish(exam) } } }
        .to change(Certification, :count).by(1).and change(Exam, :count).by(0)
      expect(exam.reload).to have_attributes(status: "passed", score: 100)
      expect(deliveries.map(&:to)).to eq([[student.email]])
    end

    it "finishing a failed exam twice creates one retake and mails once" do
      exam = new_exam
      expect { perform_enqueued_jobs { 2.times { finish(exam) } } }.to change(Exam, :count).by(1)
      expect(deliveries.map(&:to)).to eq([[student.email]])
    end

    it "cannot turn a failed exam into a pass by rewriting the answers and finishing again" do
      exam = new_exam
      log_in!(student)
      answer_all(exam, correct_count: 0)
      finish(exam)
      expect(exam.reload.status).to eq("failed")
      fixture[:questions].each { |entry| answer!(exam, entry) }
      expect { finish(exam) }.not_to change(Certification, :count)
      expect(exam.reload).to have_attributes(status: "failed", score: 0)
      expect(ExamResponse.where(exam_question: exam.exam_questions).pluck(:correct).uniq).to eq([false])
    end

    # an expired exam can no longer be finished, graded or certified
    it "rejects finishing an exam that expired a year ago" do
      exam = new_exam
      log_in!(student)
      answer_all(exam, correct_count: 3)
      exam.update!(expired_at: 1.year.ago)
      expect { finish(exam) }.not_to change(Certification, :count)
      expect(response).to redirect_to(exams_path)
      expect(flash[:alert]).to eq("This exam has expired.")
      expect(exam.reload.status).to eq("not started")
    end

    # a double-submit passes only_open_exam in both requests;
    # the grading re-checks inside a row lock, so only the first one grades.
    context "when a concurrent request has already graded the exam" do
      before do
        # The second request got past only_open_exam while the exam was still open.
        allow_any_instance_of(ExamsController).to receive(:only_open_exam)
      end

      it "does not create a second retake or send a second email for a failed exam" do
        exam = new_exam
        exam.update!(status: Exam::STATUS[:failed], score: 0)
        expect { perform_enqueued_jobs { finish(exam) } }.not_to change(Exam, :count)
        expect(response).to redirect_to(exams_path)
        expect(flash[:alert]).to eq("You cannot finish an exam that is already finished.")
        expect(deliveries).to be_empty
      end

      it "does not certify or email again for a passed exam" do
        exam = new_exam
        exam.update!(status: Exam::STATUS[:passed], score: 100)
        expect { perform_enqueued_jobs { finish(exam) } }.not_to change(Certification, :count)
        expect(flash[:alert]).to eq("You cannot finish an exam that is already finished.")
        expect(deliveries).to be_empty
      end

      it "does not grade an exam that expired in the meantime" do
        exam = new_exam
        exam.update!(expired_at: 1.minute.ago)
        expect { finish(exam) }.not_to change(Certification, :count)
        expect(flash[:alert]).to eq("This exam has expired.")
        expect(exam.reload.status).to eq("not started")
      end
    end

    it "grades under a row lock" do
      exam = new_exam
      expect_any_instance_of(Exam).to receive(:with_lock).and_call_original
      finish(exam)
      expect(exam.reload.status).to eq("failed")
    end

    # an exam with no questions is refused, not graded: failing it would issue a retake
    it "refuses to finish an exam without questions and leaves it ungraded, with no retake or email" do
      exam = new_exam(questions: [])
      expect { perform_enqueued_jobs { finish(exam) } }.not_to change(Exam, :count)
      expect(response).to redirect_to(exams_path)
      expect(flash[:alert]).to eq("This exam has no questions. Ask staff to resend it.")
      expect(exam.reload.status).to eq("not started")
      expect(deliveries).to be_empty
    end

    it "keeps the exam open, says it was not graded and mails nobody when the certification cannot be saved" do
      exam = new_exam
      answer_all(exam, correct_count: 3)
      allow(Certification).to receive(:generate_share_token).and_return(nil)
      expect { perform_enqueued_jobs { finish(exam) } }.not_to change(Certification, :count)
      expect(response).to redirect_to(exams_path)
      expect(flash[:notice]).to be_nil
      expect(flash[:alert]).to eq("Your exam could not be graded, so it is still open. " \
                                  "Staff have been told. Ask them before trying again.")
      expect(exam.reload).to have_attributes(status: "not started", score: nil)
      expect(exam).to be_open_for_answers
      expect(deliveries).to be_empty
    end

    it "fails the exam with no retake, says why and mails the result when the training has no questions" do
      exam = new_exam
      fixture[:training].questions.clear
      perform_enqueued_jobs { finish(exam) }
      expect(response).to redirect_to(exams_path)
      expect(flash[:notice]).to eq("Score: 0. You failed the exam. No retake could be sent because this training " \
                                   "has no questions at this level yet. Staff have been told.")
      expect(exam.reload).to have_attributes(status: "failed", score: 0)
      expect(Exam.where(user: student).count).to eq(1)
      expect(deliveries.map { |m| [m.to, m.subject] }).to eq([[[student.email], "You finished your exam"]])
      body = CGI.unescapeHTML(deliveries.first.body.decoded)
      expect(body).to include("No retake could be sent because this training has no questions at this level yet.")
      expect(body).not_to include("try one more time")
    end

    it "shows the result and keeps the grade when the result mail is refused; the mail fails in its own job" do
      exam = new_exam
      answer_all(exam, correct_count: 3)
      allow_any_instance_of(Mail::TestMailer).to receive(:deliver!)
        .and_raise(Net::SMTPFatalError, "mailbox unavailable")
      finish(exam)
      expect(response).to redirect_to(exams_path)
      expect(flash[:notice]).to eq("Score: 100. You passed the exam.")
      expect(exam.reload.status).to eq("passed")
      expect(Certification.where(user: student).count).to eq(1)
      expect { perform_enqueued_jobs }.to raise_error(Net::SMTPFatalError)
      expect(deliveries).to be_empty
    end

    it "delivers the result mail once its job runs, not during the request" do
      exam = new_exam
      answer_all(exam, correct_count: 3)
      finish(exam)
      expect(deliveries).to be_empty
      perform_enqueued_jobs
      expect(deliveries.map { |m| [m.to, m.subject] }).to eq([[[student.email], "You finished your exam"]])
    end

    it "answers 404 for an unknown exam id and 400-ish ParameterMissing is not used (find(nil))" do
      finish(Exam.new(id: 0))
      expect(response).to have_http_status(:not_found)
    end
  end

  # ------------------------------------------------------ create_from_training

  describe "POST /exams/create_from_training", mutant_expression: "ExamsController#create_from_training" do
    let(:second_student) { create(:user, :regular_user).tap { |u| session_record.users << u } }

    def create_from_training(session = session_record)
      post create_from_training_exams_path, params: { training_session_id: session.id }
    end

    before { log_in!(session_record.user) }

    it "creates one exam (with questions) per enrolled user, emails each and redirects to the staff dashboard" do
      second_student
      expect { perform_enqueued_jobs { create_from_training } }
        .to change(Exam, :count).by(2).and change(ExamQuestion, :count).by(2 * $n_exams_question)
      expect(response).to redirect_to(staff_dashboard_index_path(space_id: session_record.space.id))
      expect(flash[:notice]).to eq("You've successfully sent exams to all users in this training. Each exam has #{$n_exams_question} questions.")
      expect(deliveries.map { |m| [m.to.first, m.subject] })
        .to match_array([[student.email, "An exam was sent to you"], [second_student.email, "An exam was sent to you"]])
      exam = Exam.find_by!(user: student)
      expect(exam).to have_attributes(status: "not started", category: fixture[:training].name_en,
                                      training_session_id: session_record.id)
      # The app sets expired_at = DateTime.now + 3.days (a fixed 72 h); 3.days.from_now counts
      # Toronto calendar days and is 71/73 h across a DST change, so compare with the app's formula.
      expect(exam.expired_at).to be_within(1.minute).of(DateTime.now + 3.days)
    end

    it "creates every exam and redirects even when the mail for one user cannot be delivered" do
      second_student
      allow_any_instance_of(MsrMailer).to receive(:send_exam).and_wrap_original do |original, user, *rest|
        raise Net::SMTPFatalError, "mailbox unavailable" if user == student
        original.call(user, *rest)
      end
      expect { create_from_training }.to change(Exam, :count).by(2)
      expect(response).to redirect_to(staff_dashboard_index_path(space_id: session_record.space.id))
      expect(deliveries).to be_empty
      expect { perform_enqueued_jobs }.to raise_error(Net::SMTPFatalError)
      expect(Exam.where(user: [student, second_student]).count).to eq(2)
    end

    it "creates no exam for anyone when one of them cannot be created" do
      second_student
      calls = 0
      allow(ExamQuestion).to receive(:create_exam_questions).and_wrap_original do |original, *args|
        calls += 1
        raise ActiveRecord::StatementInvalid, "boom" if calls == 2
        original.call(*args)
      end
      expect { create_from_training }.not_to change(Exam, :count)
      expect(deliveries).to be_empty
    end

    it "only draws questions of the session's level and trainings" do
      other_level = create(:question, level: "Advanced")
      fixture[:training].questions << other_level
      create_from_training
      expect(Exam.find_by!(user: student).questions).not_to include(other_level)
    end

    # a session whose training has no questions at its level is refused before any exam is saved
    it "refuses with a message and saves nothing when the training has no questions at that level" do
      empty = build_exam_fixture(question_count: 0)
      empty[:session].users << create(:user, :regular_user)
      sign_in_as(:admin)
      expect { perform_enqueued_jobs { create_from_training(empty[:session]) } }.not_to change(Exam, :count)
      expect(response).to redirect_to(staff_training_session_path(empty[:session].id))
      expect(flash[:alert]).to eq("This training has no questions at this level, so no exams were created.")
      expect(deliveries).to be_empty
    end

    context "when the question pool is smaller than the exam size" do
      let(:fixture) { build_exam_fixture(question_count: 2) }

      it "still creates every exam with all the available questions and tells staff the real count" do
        second_student
        expect { perform_enqueued_jobs { create_from_training } }
          .to change(Exam, :count).by(2).and change(ExamQuestion, :count).by(4)
        expect(Exam.where(user: [student, second_student]).map { |e| e.exam_questions.count }).to eq([2, 2])
        expect(flash[:notice]).to eq("You've successfully sent exams to all users in this training. Each exam has 2 questions.")
        expect(deliveries.size).to eq(2)
      end

      it "words the count in French, singular and plural" do
        expect(I18n.t("exams.sent_to_all", count: 1, locale: :fr)).to include("1 question.")
        expect(I18n.t("exams.sent_to_all", count: 2, locale: :fr)).to include("2 questions.")
        expect(I18n.t("exams.sent_to_user", name: "Sam", count: 1, locale: :fr)).to include("Sam. Il contient 1 question.")
      end
    end

    it "shows a failure and saves nothing when an exam would get no questions" do
      allow(ExamQuestion).to receive(:create_exam_questions).and_return(0)
      expect { perform_enqueued_jobs { create_from_training } }.not_to change(Exam, :count)
      expect(flash[:notice]).to be_nil
      expect(flash[:alert]).to eq("This training has no questions at this level, so no exams were created.")
      expect(deliveries).to be_empty
    end

    it "does nothing for a session without users but still redirects" do
      empty = create(:training_session, user: session_record.user)
      empty.training.questions << create(:question, level: empty.level)
      expect { create_from_training(empty) }.not_to change(Exam, :count)
      expect(response).to redirect_to(staff_dashboard_index_path(space_id: empty.space.id))
    end

    it "answers 404 for an unknown session" do
      post create_from_training_exams_path, params: { training_session_id: 0 }
      expect(response).to have_http_status(:not_found)
    end

    # only the session's trainer or an admin may issue exams; a guest must sign in
    it "makes a guest sign in and issues nothing" do
      get logout_path
      expect { perform_enqueued_jobs { create_from_training } }.not_to change(Exam, :count)
      expect(response).to redirect_to(login_path)
      expect(deliveries).to be_empty
    end

    %i[regular staff].each do |role|
      it "refuses a #{role} who is not the session's trainer" do
        sign_in_as(role)
        expect { perform_enqueued_jobs { create_from_training } }.not_to change(Exam, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You cannot access this area.")
        expect(deliveries).to be_empty
      end
    end

    it "is allowed for an admin" do
      sign_in_as(:admin)
      expect { perform_enqueued_jobs { create_from_training } }.to change(Exam, :count).by(1)
      expect(response).to have_http_status(:found)
      expect(deliveries.size).to eq(1)
    end

    it "does not accept a GET anymore" do
      get create_from_training_exams_path, params: { training_session_id: session_record.id }
      expect(response).to have_http_status(:not_found) # routed to exams#show with id "create_from_training"
      expect(Exam.count).to eq(0)
    end
  end

  describe "POST /exams/create_for_single_user", mutant_expression: "ExamsController#create_for_single_user" do
    def create_for_single_user(user, session = session_record)
      post create_for_single_user_exams_path, params: { training_session_id: session.id, user_id: user.id }
    end

    before { log_in!(session_record.user) }

    it "creates the exam for that user, emails only that user, and redirects to the staff session page" do
      other = create(:user, :regular_user)
      session_record.users << other
      expect do
        perform_enqueued_jobs do
          create_for_single_user(student)
        end
      end.to change { Exam.where(user: student).count }.by(1)
      expect(response).to redirect_to(staff_training_session_path(session_record.id))
      expect(deliveries.map(&:to)).to eq([[student.email]])
      expect(deliveries.first.subject).to eq("An exam was sent to you")
      expect(flash[:notice]).to eq("You've successfully sent the exam to #{student.name}. It has #{$n_exams_question} questions.")
      expect(Exam.last.exam_questions.count).to eq($n_exams_question)
    end

    # any user may be sent a session's exam (user decision 2026-10-26, e.g. walk-ins)
    it "does not require the user to be enrolled in the session" do
      stranger = create(:user, :regular_user)
      expect { create_for_single_user(stranger) }.to change { Exam.where(user: stranger).count }.by(1)
    end

    it "refuses with a message and saves nothing when the training has no questions at that level" do
      empty = build_exam_fixture(question_count: 0)
      sign_in_as(:admin)
      expect { perform_enqueued_jobs { create_for_single_user(empty[:user], empty[:session]) } }.not_to change(Exam, :count)
      expect(response).to redirect_to(staff_training_session_path(empty[:session].id))
      expect(flash[:alert]).to eq("This training has no questions at this level, so no exams were created.")
      expect(deliveries).to be_empty
    end

    context "when the question pool is smaller than the exam size" do
      let(:fixture) { build_exam_fixture(question_count: 1) }

      it "still creates the exam with all the available questions and tells staff the real count" do
        expect { perform_enqueued_jobs { create_for_single_user(student) } }.to change { Exam.where(user: student).count }.by(1)
        expect(Exam.find_by!(user: student).exam_questions.count).to eq(1)
        expect(flash[:notice]).to eq("You've successfully sent the exam to #{student.name}. It has 1 question.")
        expect(deliveries.size).to eq(1)
      end
    end

    it "shows a failure and saves nothing when the exam would get no questions" do
      allow(ExamQuestion).to receive(:create_exam_questions).and_return(0)
      expect { perform_enqueued_jobs { create_for_single_user(student) } }.not_to change(Exam, :count)
      expect(flash[:notice]).to be_nil
      expect(flash[:alert]).to eq("This training has no questions at this level, so no exams were created.")
      expect(deliveries).to be_empty
    end

    it "makes a guest sign in and issues nothing" do
      get logout_path
      expect { create_for_single_user(student) }.not_to change(Exam, :count)
      expect(response).to redirect_to(login_path)
    end

    %i[regular staff].each do |role|
      it "refuses a #{role} who is not the session's trainer" do
        sign_in_as(role)
        expect { create_for_single_user(student) }.not_to change(Exam, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You cannot access this area.")
      end
    end

    it "is allowed for an admin" do
      sign_in_as(:admin)
      expect { create_for_single_user(student) }.to change { Exam.where(user: student).count }.by(1)
    end

    it "answers 404 for an unknown user or session" do
      post create_for_single_user_exams_path, params: { training_session_id: session_record.id, user_id: 0 }
      expect(response).to have_http_status(:not_found)
      post create_for_single_user_exams_path, params: { training_session_id: 0, user_id: student.id }
      expect(response).to have_http_status(:not_found)
    end
  end

  # ----------------------------------------------------------------- destroy

  describe "DELETE /exams/:id", mutant_expression: "ExamsController#destroy" do
    let!(:exam) { new_exam }

    # destroy is admin-only (a guest must sign in)
    it "makes a guest sign in and deletes nothing" do
      expect { delete exam_path(exam) }.not_to change(Exam, :count)
      expect(response).to redirect_to(login_path)
    end

    %i[regular staff].each do |role|
      it "does not let a #{role} delete the exam" do
        sign_in_as(role)
        expect { delete exam_path(exam) }.not_to change(Exam, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end
    end

    it "does not let the exam's owner delete it" do
      log_in!(student)
      expect { delete exam_path(exam) }.not_to change(Exam, :count)
    end

    it "deletes the exam and its questions for an admin" do
      sign_in_as(:admin)
      expect { delete exam_path(exam) }.to change(Exam, :count).by(-1)
        .and change(ExamQuestion, :count).by(-fixture[:questions].size)
      expect(response).to redirect_to(exams_path)
      expect(flash[:notice]).to eq("Exam Deleted")
    end

    it "keeps the responses' rows but loses the exam link (exam_questions are destroyed, responses are not)" do
      log_in!(student)
      answer!(exam, fixture[:questions].first)
      sign_in_as(:admin)
      expect { delete exam_path(exam) }.not_to change(ExamResponse, :count)
    end

    it "answers 404 for an unknown id" do
      sign_in_as(:admin)
      delete exam_path(0)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /exams (no exams route)" do
    it "is not routed to the exams controller and creates no exam" do
      sign_in_as(:admin)
      expect(Rails.application.routes.recognize_path("/exams", method: :post)[:controller]).not_to eq("exams")
      expect { post "/exams" }.not_to change(Exam, :count)
    end
  end
end
