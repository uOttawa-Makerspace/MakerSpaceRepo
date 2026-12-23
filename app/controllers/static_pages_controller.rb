# frozen_string_literal: true

class StaticPagesController < SessionsController
  include TurnstileHelper
  include CalendarWindowed

  before_action :current_user, except: [:reset_password]
  before_action :no_container, except: :about

  def home
    # Initialize defaults so view partials never encounter nil
    @user_skills = []
    @user_tracks = []
    @volunteer_program_shadowing_scheduled = []
    @volunteer_program_your_tasks = []
    @hours_calendars = StaffNeededCalendar.open_hours

    # The member cards are shown only to a signed-in user (a guest is User.new), so
    # their queries run only then.
    load_member_sections(current_user) if signed_in?

    @recent_projects = recent_projects
    @workshops = cached_workshops
    @makerstore_links = cached_makerstore_links
  end

  def about; end

  def contact
    @contact_info = ContactInfo.all.order(name: :asc)
  end

  def terms_of_service; end

  def hours
    @contact_info = ContactInfo.where(show_hours: true).order(name: :asc).includes(:opening_hours)
    @hours_calendars = StaffNeededCalendar.open_hours
    respond_to do |format|
      format.html { render :hours }
      format.json { render json: @contact_info.map { |contact| hours_json(contact) } }
    end
  end

  # The opening hours of the spaces: the occurrences in the range the calendar shows (CalendarWindow), or in the
  # current week when no range is given.
  def open_hours
    window = CalendarWindow.from_params(params)
    window = CalendarWindow.week_of(Time.current) if window == CalendarWindow::ALL
    render json: StaffNeededCalendar.open_hours.flat_map { |calendar| calendar.feed_sources(window, name: calendar.hours_name) }
  end

  def calendar; end
  def forgot_password; end
  def get_involved; end
  def resources; end

  def join_team_program
    if signed_in?
      if Program.join(current_user, Program::TEAMS)
        flash[:notice] = 'You have successfully joined the Teams Program! See below for more information.'
      else
        flash[:alert] = 'You are already part of the Teams Program.'
      end
    else
      flash[:alert] = 'You need to sign in to join the Teams Program.'
    end
    redirect_to root_path
  end

  # How long the homepage keeps the empty list of a feed that could not be read before it asks the feed again.
  UNREADABLE_FEED_TTL = 1.minute

  RESET_PASSWORD_NOTICE = 'A reset link email has been sent to the email if the account exists.'

  # Per client IP. UsersController#reset_password_confirmation has the same limit (its own count) and the
  # same answer when throttled.
  RESET_PASSWORD_RATE_LIMIT = { to: 30, within: 1.hour, name: 'reset-ip', by: -> { request.remote_ip } }.freeze

  rate_limit(**RESET_PASSWORD_RATE_LIMIT, only: :reset_password, with: -> { reset_password_response })

  def reset_password
    alert = reset_password_refusal
    if alert
      flash.now[:alert] = alert
      return render :forgot_password
    end

    email = params[:email].to_s.strip.downcase
    user = User.find_by(email: email) if email.length <= 254
    user.send_password_reset if user && mail_budget_left?('reset', email)
    reset_password_response
  end

  def report_repository
    if signed_in?
      repository = Repository.find(params[:repository_id])
      MsrMailer.repo_report(repository, current_user).deliver_now
      flash[:alert] = 'Repository has been reported'
    else
      flash[:alert] = 'Please login if you wish to report this repository'
    end
    redirect_back(fallback_location: root_path)
  end

  private

  # A contact as GET /hours.json gives it, with the periods a visitor sees (ContactInfo#public_opening_hours).
  def hours_json(contact)
    contact.as_json(only: %i[name email address phone_number show_hours])
      .merge("opening_hours" => contact.public_opening_hours.as_json)
  end

  # Why the forgot password form is shown again (the captcha failed, or no email was given), or nil.
  def reset_password_refusal
    return 'There was a problem with the captcha, please try again.' unless verify_turnstile

    'Please enter an email address.' if params[:email].blank?
  end

  def load_member_sections(user)
    @volunteer_program_shadowing_scheduled = shadowing_shift_entries(user)
    @volunteer_program_your_tasks = open_task_entries(user)
    @user_skills = skill_entries(user)
    @user_tracks = track_progress_entries(user)
  end

  # Title (in the page's language) and id of the user's five most recently changed open tasks.
  def open_task_entries(user)
    user
      .volunteer_task_joins
      .joined
      .includes(:volunteer_task)
      .where(volunteer_tasks: { status: 'open' })
      .order(updated_at: :desc)
      .limit(5)
      .map { |join| [join.volunteer_task.localized_title, join.volunteer_task_id] }
  end

  # [training name, level] in the page's language. The join leaves out a certification without a session or
  # training; eager_load reads both in the same query.
  def skill_entries(user)
    Certification
      .where(user_id: user.id)
      .joins(training_session: :training)
      .eager_load(training_session: :training)
      .limit(5)
      .map { |certification| skill_entry(certification.training_session) }
  end

  def skill_entry(session) = [session.training.localized_name, TrainingLevel.label(session.level)]

  # [training name, "completed/total"] per training the user has a track in.
  def track_progress_entries(user)
    total_tracks = cached_total_tracks
    user
      .learning_module_tracks
      .includes(learning_module: :training)
      .group_by { |x| x.learning_module.training.name_en }
      .map { |key, tracks| track_entry(tracks, total_tracks[key] || 0) }
  end

  def track_entry(tracks, total)
    [tracks.first.learning_module.training.localized_name, "#{tracks.count(&:completed?)}/#{total}"]
  end

  # Cached total tracks count
  def cached_total_tracks
    Rails.cache.fetch('LearningModuleTotalTracks', expires_in: 1.hour) do
      LearningModule.unscope(:order).joins(:training).group('trainings.name_en').count
    end
  end

  def recent_projects
    Repository
      .public_repos
      .includes(:owner)
      .order(created_at: :desc)
      .limit(8)
  end

  # Cached Workshops (SimpliEvents; Workshop values)
  def cached_workshops
    cached_feed('HomeWorkshops', 'SimpliEvents', expires_in: 15.minutes) do
      fetch_simpli_events
    end
  end

  # Cached MakerStore Links (StoreCollection values)
  def cached_makerstore_links
    cached_feed('HomeStoreCollections', 'Shopify collections', expires_in: 1.hour) do
      home_makerstore_links
    end
  end

  # The items the block reads from an outside feed, cached for `expires_in`. When the feed fails (FeedItems::FAILURES),
  # the page shows none, the failure is logged and reported (FeedItems.report_unreadable), and that empty list is
  # cached for only UNREADABLE_FEED_TTL: the feed is asked again soon, but not on every request while it is down.
  # Anything else raises.
  def cached_feed(key, feed, expires_in:)
    Rails.cache.fetch(key, expires_in: expires_in, race_condition_ttl: 15.seconds) do |_key, options|
      yield
    rescue *FeedItems::FAILURES => e
      options.expires_in = UNREADABLE_FEED_TTL
      FeedItems.report_unreadable(feed, e)
      []
    end
  end

  # [space name or nil, "Monday 10:00 - 13:00"] per shadowing shift; a shift
  # without a space has no name, and a stored shift missing a time is left out.
  def shadowing_shift_entries(user)
    user.shadowing_hours.complete.includes(:space).map do |hours|
      end_time = hours.end_time.strftime('%H:%M')
      formatted_time = "#{I18n.l hours.start_time, format: '%A %H:%M'} - #{end_time}"
      [hours.space&.name, formatted_time]
    end
  end

  # The same answer whether or not the address belongs to an account, and when throttled.
  def reset_password_response
    flash.now[:notice] = RESET_PASSWORD_NOTICE
    render :forgot_password
  end

  # The upcoming workshops of the simpli.events organizer feed. Raises FeedItems::Unreadable for an answer other than
  # success, a network failure (FeedItems.request) or a body that is not an object, and JSON::ParserError for a body
  # that is not JSON.
  def fetch_simpli_events
    response = FeedItems.request { simpli_events_response }
    raise FeedItems::Unreadable, "HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    # to_s: a 204 has no body, and an empty body is not JSON.
    feed = JSON.parse(response.body.to_s)
    raise FeedItems::Unreadable, 'the answer is not an object' unless feed.is_a?(Hash)

    Workshop.upcoming(feed['events'])
  end

  def simpli_events_response
    uri = URI('https://simpli.events/api/organizer/44d09ce5-5999-4bd9-82eb-8a9772963223')
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 2
    http.read_timeout = 3
    http.get(uri.request_uri)
  end

  # The homepage store links: the usable ones of the makerspace store's first collections (Payments::ShopifyCatalog).
  def home_makerstore_links
    StoreCollection.usable(Payments::ShopifyCatalog.makerstore_collections)
  end
end
