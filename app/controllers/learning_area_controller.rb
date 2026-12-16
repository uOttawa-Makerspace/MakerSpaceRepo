class LearningAreaController < DevelopmentProgramsController
  include AdminOnly
  # Package scripts are static files loaded by <script> tags, not dynamic
  # responses; the cross-origin JavaScript check would answer them 422.
  skip_after_action :verify_same_origin_request, only: :serve_scorm_asset, raise: false
  before_action :ensure_admin, only: %i[new create edit update destroy reorder retry_scorm]
  before_action :set_learning_module,
                only: %i[
                  show
                  destroy
                  edit
                  update
                  scorm_launch
                  serve_scorm_asset
                  scorm_commit
                  retry_scorm
                ]

  # A byte-range answer covers at most this much
  SCORM_RANGE_WINDOW = 5.megabytes

  before_action :form_training_data, only: %i[new edit create update]
  before_action :with_development_header

  def index
    # Get all modules, group by training and separate into subskills. Modules
    # with no subskill get put in a separate subskill page.
    @learning_modules =
      LearningModule
        .includes(photos_attachments: :blob)
        .includes(:training)
        .group_by(&:training)
        .sort_by { |training, _| [training ? 0 : 1, training&.name.to_s] }
        .to_h
        .transform_values do |modules|
          modules.sort_by { |m| LearningModule.levels.keys.index(m.level) }
        end
    load_tracks_by_module
    @completed_module_ids = current_user.completed_learning_module_ids.to_set
  end

  def new
    @learning_module = LearningModule.new
  end

  def show
    load_tracks_by_module
  end

  def subskill
    @subskill = params[:subskill]
    @learning_modules = LearningModule.where(subskill: params[:subskill]).includes(:scorm_package_attachment).to_a
    LearningModule.preload_content_attachments(@learning_modules)
    load_tracks_by_module
  end

  def create
    @learning_module = LearningModule.new(learning_module_params)
    if @learning_module.save
      @learning_module.process_scorm_package
      redirect_to learning_area_path(@learning_module.id),
                  notice: t('learning_area.flash.created')
    else
      flash.now[:alert] = validation_message(@learning_module, 'errors.learning_area.not_created')
      render 'new', status: :unprocessable_content
    end
  end

  def destroy
    @learning_module.destroy
    respond_to do |format|
      format.html do
        redirect_to learning_area_index_path,
                    notice: t('learning_area.flash.deleted')
      end
      format.json { head :no_content }
    end
  end

  def edit
  end

  def update
    if @learning_module.update(learning_module_params_keeping_project_files)
      @learning_module.process_scorm_package
      redirect_to learning_area_path(@learning_module.id),
                  notice: t('learning_area.flash.updated')
    else
      flash.now[:alert] = validation_message(@learning_module, "errors.learning_area.not_updated")
      @training_categories = Training.all.order(:name).pluck(:name, :id)
      render "edit", status: :unprocessable_content
    end
  end

  def scorm_launch
    unless @learning_module.scorm_ready?
      return(
        render json: {
                 error: 'SCORM package not ready'
               },
               status: :unprocessable_entity
      )
    end

    redirect_to scorm_asset_learning_area_url(
                  @learning_module,
                  path: @learning_module.scorm_entry_point
                ),
                allow_other_host: true
  end

  def serve_scorm_asset
    return scorm_refusal(:not_found) unless @learning_module.scorm_ready?

    # Reconstruct blob key from request path and stored prefix. Stored names
    # are NFC, so a link written in another normalization form still finds them.
    path = params[:path].to_s
    return scorm_refusal(:not_found) unless path.valid_encoding?

    path = path.unicode_normalize(:nfc)
    key = "#{@learning_module.scorm_prefix}/#{path}"
    blob = @learning_module.scorm_package_files.blobs.find_by(key: key)
    return scorm_refusal(:not_found) unless blob

    ext = File.extname(path.presence || blob.filename.to_s)
    content_type = Rack::Mime.mime_type(ext, blob.content_type || 'application/octet-stream')

    stream_scorm_blob blob, content_type
  end

  def retry_scorm
    if @learning_module.retry_scorm_extraction
      notice = t('learning_area.flash.retry_queued')
    else
      alert = t('learning_area.flash.retry_refused')
    end
    redirect_to edit_learning_area_path(@learning_module.id), notice:, alert:
  end

  def scorm_commit
    # Progress is only reported by the module's own package once it has been extracted
    unless @learning_module.scorm_trackable?
      return(
        render json: {
                 error: 'SCORM package not ready'
               },
               status: :unprocessable_entity
      )
    end

    # Params are checked before any row is written: a rejected commit stores nothing
    scorm_state = scorm_state_params
    LearningModuleTrack.transaction do
      LearningModuleTrack
        .for_user_and_module!(current_user, @learning_module)
        .update(scorm_state: scorm_state)
    end

    head :ok
  end

  # The listed modules take the existing order values, lowest first, in the
  # given sequence. An unknown id refuses the whole request (404) and nothing
  # is reordered.
  def reorder
    ids = Array(params[:data]).uniq
    return head :bad_request if ids.empty?

    found = LearningModule.find(ids).index_by { |lm| lm.id.to_s }
    modules = ids.map { |id| found.fetch(id.to_s) }
    slots = modules.map(&:order).sort
    LearningModule.transaction { modules.zip(slots) { |lm, slot| lm.update!(order: slot) } }

    respond_to do |format|
      format.html do
        redirect_to learning_area_index_path,
                    notice: t('learning_area.flash.reordered')
      end
      format.json { render json: { status: :ok } }
    end
  end

  private

  # The signed-in user's tracks, read once for the page and keyed by module, so each module shows its status without
  # a query of its own.
  def load_tracks_by_module
    @tracks_by_module = current_user.learning_module_tracks.index_by(&:learning_module_id)
  end

  # A minimal answer: no success headers are set before the content is known
  # to be readable, so there is nothing to clear.
  def scorm_refusal(status, headers = {})
    headers.each { |name, value| response.headers[name] = value }
    response.cache_control.replace(no_store: true)
    head status
  end

  # ActiveStorage's send_blob_stream serves html, scripts and styles as a
  # download, which package content must not be, so the type, inline
  # disposition and byte ranges (RFC 9110) are handled here. The response is a
  # plain body with an exact Content-Length, not a live stream.
  def stream_scorm_blob(blob, content_type)
    # A cached copy is confirmed before anything is read from storage
    if request.etag_matches?(scorm_etag(blob))
      set_scorm_validators(blob)
      return head :not_modified
    end

    size = blob.byte_size
    range = scorm_byte_range(request.headers['Range'], size)
    if range == :unsatisfiable
      return scorm_refusal(:range_not_satisfiable, 'Content-Range' => "bytes */#{size}")
    end

    # A whole file is read in 1 MB ranged slices too: media players ask for
    # ranges anyway, so one code path serves both.
    sent = range || scorm_whole_file_range(size)
    body = []
    # HEAD reads nothing from storage, so a missing file still answers 200 there
    if sent && !request.head?
      body = open_scorm_body(blob, sent)
      return unless body
    end

    set_scorm_headers(blob, content_type, sent, range)
    self.response_body = body
  end

  # The body for the range, or nil after answering a refusal: 404 when the stored file is gone, 500 when the storage
  # service failed (reported). Any other error is a bug and is not rescued.
  def open_scorm_body(blob, sent)
    ScormAssetBody.open(blob, sent)
  rescue ActiveStorage::FileNotFoundError
    scorm_refusal(:not_found)
    nil
  rescue StandardError => e
    raise unless StorageErrors.failure?(e) || e.is_a?(ScormAssetBody::ShortRead)

    Rails.error.report(e, handled: true, context: { blob_id: blob.id })
    scorm_refusal(:internal_server_error)
    nil
  end

  # nil for an empty file: there is nothing to read
  def scorm_whole_file_range(size)
    0..(size - 1) if size.positive?
  end

  def set_scorm_headers(blob, content_type, sent, range)
    response.headers['Content-Type'] = content_type
    response.headers['Content-Disposition'] =
      ActionDispatch::Http::ContentDisposition.format(disposition: 'inline', filename: blob.filename.sanitized)
    response.headers['Accept-Ranges'] = 'bytes'
    response.headers['Content-Length'] = (sent ? sent.size : 0).to_s
    set_scorm_validators(blob)
    if range
      response.headers['Content-Range'] = "bytes #{range.begin}-#{range.end}/#{blob.byte_size}"
      self.status = :partial_content
    end
  end

  # A validator of our own keeps Rack::ETag from reading the body to make one
  def scorm_etag(blob)
    %("#{blob.checksum}")
  end

  # The route needs a signed-in user, so shared caches must not keep it
  def set_scorm_validators(blob)
    response.headers['ETag'] = scorm_etag(blob)
    expires_in 1.year, public: false
  end

  # The single satisfiable range to send (clamped to the window), :unsatisfiable,
  # or nil when the header is absent or to be ignored (other unit, malformed,
  # reversed, several ranges, empty file) and the whole file is sent.
  def scorm_byte_range(header, size)
    match = /\Abytes=(\d*)-(\d*)\z/i.match(header.to_s.strip)
    return if match.nil? || size.zero?

    first, last = match.captures
    range = first.empty? ? scorm_suffix_range(last, size) : scorm_explicit_range(first.to_i, last, size)
    return range unless range.is_a?(Range)

    range.begin..[range.end, range.begin + SCORM_RANGE_WINDOW - 1].min
  end

  # "bytes=-N": the last N bytes
  def scorm_suffix_range(last, size)
    return if last.empty?
    return :unsatisfiable if last.to_i.zero?

    [size - last.to_i, 0].max..(size - 1)
  end

  # "bytes=A-" or "bytes=A-B", the end clamped to the last byte
  def scorm_explicit_range(start, last, size)
    stop = last.empty? ? size - 1 : last.to_i
    return if stop < start
    return :unsatisfiable if start >= size

    start..[stop, size - 1].min
  end

  # Can get module by numeric ID or by a custom shortcut
  def set_learning_module
    @learning_module =
      if params[:shortcut]
        LearningModule.find_by_shortcut!(params[:shortcut])
      else
        LearningModule.find(params[:id])
      end
  end

  def form_training_data
    @training_categories ||= Training.all.order(:name).pluck(:name, :id)
    @training_levels ||= LearningModule.levels.keys.map { |key| [t("learning_area.levels.#{key}"), key] }
    @subskills ||= LearningModule.unscope(:order).distinct.pluck(:subskill)
  end

  def learning_module_params
    params.require(:learning_module).permit(
      :title,
      :title_fr,
      :description,
      :description_fr,
      :shortcut_name,
      :training_id,
      :level,
      :subskill,
      :scorm_package,
      :scorm_enabled,
      photos: [],
      project_files: [],
      videos: []
    )
  end

  # The edit form lists no stored project files, so assigning the submitted
  # ones would replace them all. Submit the stored files again with the new ones.
  def learning_module_params_keeping_project_files
    attributes = learning_module_params
    return attributes unless attributes.key?(:project_files)

    attributes.merge(
      project_files: @learning_module.project_files.map(&:signed_id) + attributes[:project_files].compact_blank
    )
  end

  def scorm_state_params
    # Keys lifted from flattened scorm-again format
    params
      .permit(
        :'cmi.completion_status',
        :'cmi.core.lesson_status',
        :'cmi.exit',
        :'cmi.location',
        :'cmi.progress_measure',
        :'cmi.score.scaled',
        :'cmi.score.raw',
        :'cmi.score.min',
        :'cmi.score.max',
        :'cmi.session_time',
        :'cmi.success_status',
        :'cmi.suspend_data',
        :'cmi.comments_from_learner',
        learner_preference: %i[
          audio_level
          language
          delivery_speed
          audio_captioning
        ]
      )
      .tap do |whitelisted|
        # Limit suspend data to 64kb, per the standard
        if (suspend_data = whitelisted[:'cmi.suspend_data']).is_a?(String) &&
             suspend_data.length > 64_000
          raise ActionController::BadRequest,
                'suspend_data exceeds 64k character limit'
        end
      end
  end
end
