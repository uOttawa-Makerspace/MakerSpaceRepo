class ScormExtractor
  MANIFEST_FILE = 'imsmanifest.xml'
  # How often a running extraction refreshes the status time, so that
  # LearningModule#scorm_stalled? means "no progress for the bound".
  HEARTBEAT_EVERY = 30.seconds

  # The package itself is unusable; the message is shown to staff.
  class InvalidPackage < StandardError
  end

  # A newer extraction took over this module while this one was running.
  class Superseded < StandardError
  end

  # Every run ends in ready or failed (with a reason). A run that dies without
  # getting to either is detected through LearningModule#scorm_stalled?.
  def self.extract(learning_module)
    new(learning_module).extract
  end

  def initialize(learning_module)
    @learning_module = learning_module
    @uploaded = []
    @published = false
  end

  def extract
    unless claim
      Rails.logger.info "SCORM extract for learning module #{@learning_module.id} skipped, not waiting for extraction"
      return nil
    end

    begin
      run
    rescue Superseded
      Rails.logger.info "SCORM extract for learning module #{@learning_module.id} superseded by a newer one"
    rescue InvalidPackage => e
      fail!(e.message)
    rescue Zip::Error => e
      Rails.logger.warn "SCORM package of learning module #{@learning_module.id} is not a zip: #{e.message}"
      fail!('the file is not a valid zip archive')
    rescue StandardError => e
      Rails.logger.error "SCORM extraction failed: #{e.message}\n#{e.backtrace.join("\n")}"
      fail!("extraction error (#{e.class.name})")
      raise e
    ensure
      discard_uploaded unless @published
    end
  end

  private

  # The module's rows with this run's claim on them
  def claimed
    LearningModule.unscope(:order).where(
      id: @learning_module.id,
      scorm_status: :processing,
      scorm_status_changed_at: @token
    )
  end

  # Only the extraction a module is waiting for may run (pending after an
  # upload or a retry, or a processing one that stopped making progress), and
  # only one at a time. The status time doubles as the claim token: every
  # update below is conditional on it, so a run that was taken over notices.
  def claim
    now = Time.current.floor(6)
    taken =
      LearningModule
        .unscope(:order)
        .where(id: @learning_module.id)
        .where(
          'scorm_status = :pending OR (scorm_status = :processing AND (scorm_status_changed_at IS NULL OR scorm_status_changed_at < :bound))',
          pending: LearningModule.scorm_statuses[:pending],
          processing: LearningModule.scorm_statuses[:processing],
          bound: LearningModule::SCORM_STALL_AFTER.ago
        )
        .update_all(scorm_status: LearningModule.scorm_statuses[:processing], scorm_status_changed_at: now)
    @token = now if taken == 1
    taken == 1
  end

  def heartbeat
    return if @token > HEARTBEAT_EVERY.ago

    now = Time.current.floor(6)
    raise Superseded unless claimed.update_all(scorm_status_changed_at: now) == 1
    @token = now
  end

  def fail!(reason)
    Rails.logger.warn "SCORM extract for learning module #{@learning_module.id} failed: #{reason}"
    claimed.update_all(
      scorm_status: LearningModule.scorm_statuses[:failed],
      scorm_status_changed_at: Time.current,
      scorm_error: reason.truncate(255)
    )
  end

  # A manifest link as a stored path: without query or fragment, decoded, NFC
  def href_path(href)
    path = href.split(/[?#]/, 2).first.to_s
    path = CGI.unescapeURIComponent(path) if path.valid_encoding?
    path.unicode_normalize(:nfc).split('/').reject { |segment| segment.empty? || segment == '.' }.join('/')
  rescue ArgumentError, Encoding::UndefinedConversionError
    path.to_s
  end

  # Files this run uploaded but never attached
  def discard_uploaded
    @uploaded.each do |blob|
      blob.purge
    rescue StandardError => e
      HandledError.report(e, severity: :warning, source: "scorm_extractor.discard_uploaded", blob_id: blob.id)
    end
  end

  # The module and its package are read only now, under the claim: until then a save may replace or remove it.
  def claimed_package
    @learning_module.reload
    raise Superseded unless @learning_module.scorm_package.attached?

    @learning_module.scorm_package
  end

  def run
    prefix = "scorm/learning_modules/#{Rails.env}_#{@learning_module.id}_#{SecureRandom.uuid}"

    Rails.logger.info "Starting SCORM extract for learning module #{@learning_module.id}"

    old_blobs = []

    claimed_package.blob.open do |tmp|
      Zip::File.open(tmp.path) do |zip|
        files, scorm_entry_point = checked_files(zip)
        upload(files, prefix)
        old_blobs = publish(prefix, scorm_entry_point)
        @published = true
      end
    end

    purge_previous(old_blobs)
  end

  # Everything is checked before anything is uploaded: a package with a path
  # that could leave its folder, a file the package needs that is not content,
  # or two files with one final path is rejected whole rather than half used.
  # Returns the [entry, stored name] pairs to upload and the entry point.
  def checked_files(zip)
    all_paths = zip.entries.reject(&:directory?).map { |entry| PackagePath.new(entry) }
    reject_unsafe_path(all_paths)

    paths, skipped = all_paths.partition { |path| !path.non_content? }

    manifest = top_manifest(paths)
    root_segments = manifest.segments[0...-1]

    xml = Nokogiri.XML(manifest.entry.get_input_stream.read)
    scorm_entry_point = xml.xpath("//*[local-name()='resource'][@href]").first&.[]('href')

    reject_skipped_needed_file(xml, scorm_entry_point, skipped, root_segments)

    files = paths.map { |path| [path.entry, path.rooted(root_segments).join('/')] }
    reject_duplicate_path(files)

    [files, scorm_entry_point]
  end

  def reject_unsafe_path(paths)
    return unless (unsafe = paths.find(&:unsafe?))

    raise InvalidPackage, %(the package contains a file path that is not allowed: "#{unsafe.display}")
  end

  # The single manifest with the fewest path segments
  def top_manifest(paths)
    manifests = paths.select { |path| path.segments.last == MANIFEST_FILE }
    raise InvalidPackage, "no #{MANIFEST_FILE} found" if manifests.empty?

    shallowest = manifests.map { |path| path.segments.size }.min
    top = manifests.select { |path| path.segments.size == shallowest }
    raise InvalidPackage, "more than one #{MANIFEST_FILE} at the same folder level" if top.size > 1

    top.first
  end

  def reject_skipped_needed_file(xml, scorm_entry_point, skipped, root_segments)
    skipped_paths = skipped.map { |path| path.rooted(root_segments).join('/') }
    needed = [scorm_entry_point, *xml.xpath("//*[local-name()='file'][@href]").map { |node| node['href'] }].compact
    return unless (missing = needed.map { |href| href_path(href) }.find { |path| skipped_paths.include?(path) })

    raise InvalidPackage, %(the package needs a file that was skipped: "#{missing.truncate(120)}")
  end

  def reject_duplicate_path(files)
    return unless (duplicate = files.group_by(&:last).find { |_, same| same.size > 1 })

    raise InvalidPackage, %(duplicate file path: "#{duplicate.first.truncate(120)}")
  end

  def upload(files, prefix)
    files.each do |entry, normalized_name|
      heartbeat

      ext = File.extname(normalized_name)
      content_type = Rack::Mime.mime_type(ext, 'application/octet-stream')

      @uploaded << ActiveStorage::Blob.create_and_upload!(
        io: entry.get_input_stream,
        filename: normalized_name,
        content_type: content_type,
        key: "#{prefix}/#{normalized_name}"
      )
    end
  end

  # Swap the attachments in only while this run still holds the claim.
  # The previous files are deleted after the commit, so a failure here
  # leaves the old attachments pointing at files that still exist.
  # Returns the previous blobs.
  def publish(prefix, scorm_entry_point)
    LearningModule.transaction do
      raise Superseded unless claimed.lock.exists?

      old_attachments = @learning_module.scorm_package_files.attachments.to_a
      old_blobs = old_attachments.map(&:blob)
      old_attachments.each(&:delete)
      @learning_module.scorm_package_files.reset
      @learning_module.scorm_package_files.attach(@uploaded)

      @learning_module.update!(
        scorm_prefix: prefix,
        scorm_entry_point: scorm_entry_point,
        scorm_status: :ready,
        scorm_status_changed_at: Time.current
      )
      old_blobs
    end
  end

  def purge_previous(old_blobs)
    old_blobs.each do |blob|
      blob.purge
    rescue StandardError => e
      HandledError.report(e, severity: :warning, source: "scorm_extractor.purge_previous", blob_id: blob.id)
    end
  end
end
