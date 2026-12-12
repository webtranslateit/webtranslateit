# frozen_string_literal: true

module WebTranslateIt

  module Backend

    # What API v2 does with file content: download, upload, create, delete, rename. A failure
    # of one file becomes a failed Result and the command carries on; a failure which would
    # repeat for every file (a bad token, a frozen account) stops it with a Backend::Error.
    module V2Transfers # rubocop:todo Metrics/ModuleLength

      SKIP_NOTE = "Skipped: translations of this format can't be uploaded"
      MAX_WAIT = 1800
      LABEL_NOTE = 'Note: --label is not available in API v2 yet; pushing through API v1 with the same API token.'

      # Fetch a language file. A file which is current is skipped without a request, otherwise
      # the request is conditional on the local copy.
      def download(file, force: false) # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity
        display = file.display_columns
        return refuse_path(file, display) if unsafe_path?(file.file_path)
        return file.skipped unless outdated?(file, force: force)

        attempt(display) do
          etag = (file.local_checksum if !force && file.exists?).to_s
          etag = nil if etag.empty?
          result = client.download(project_id, file.id, file.locale, etag: etag)
          write(file, result.body) unless result.not_modified?
          Result.new(true, display + [StringUtil.success(result.not_modified? ? 'Skipped' : 'OK')])
        end
      end

      # A file whose translations moved on has to be fetched too, whatever its checksum.
      def outdated?(file, force: false)
        force || !current?(file)
      end

      # One zip for every locale, built in the background by the server. Says why and answers nil when
      # there is none to be had: the files can still be downloaded one by one.
      def archive(locales)
        polls = -1
        client.archive(project_id, locales: locales) { |archive| report_archive(archive, polls += 1) }.body
      rescue SDK::Error => e
        message = V2Errors.message(e, debug: WebTranslateIt::Connection.debug)
        raise Error, message if V2Errors.fatal?(e)

        puts "Couldn't get an archive of the files: #{message}"
        nil
      end

      # Writes a file taken out of an archive.
      def save(file, content)
        display = file.display_columns
        return refuse_path(file, display) if unsafe_path?(file.file_path)

        attempt(display) do
          write(file, content)
          Result.new(true, display + [StringUtil.success('OK')])
        end
      end

      def remote_content(file)
        client.download(project_id, file.id, file.locale).body
      rescue SDK::Error => e
        @last_error = V2Errors.message(e, debug: WebTranslateIt::Connection.debug)
        raise Error, @last_error if V2Errors.fatal?(e)

        nil
      end

      # Pushes a file. With `wait: false` the import is only queued: the Result carries it.
      # A label is not part of API v2 yet, so such a push goes through API v1 with the same token.
      def upload(file, merge: false, ignore_missing: false, label: nil, minor_changes: false, force: false, wait: true, **) # rubocop:todo Metrics/AbcSize
        return upload_with_label(file, merge: merge, ignore_missing: ignore_missing, label: label, minor_changes: minor_changes, force: force) unless label.to_s.empty?

        display = [file.file_path, file.checksum_display]
        return missing_locally(display, "Can't push #{file.file_path}. File doesn't exist locally.") unless file.exists?
        return Result.new(true, display + [StringUtil.success('Skipped')]) unless force || file.remote_checksum.to_s.downcase != file.local_checksum

        attempt(display) do
          # The upload is queued here and waited for below, so that a wait which times out tells
          # an upload which never happened (another import is running) from a slow import of ours.
          result = client.push(project_id, file.id, file.locale, Pathname(file.file_path), wait: false, merge: merge, keep_missing: ignore_missing, minor_changes: minor_changes)
          pushed(file, display, result, wait)
        end
      end

      # Pushes several files. Their imports are queued first, then waited for together, instead of
      # waiting for each file in turn. Every file is yielded with its Result as soon as it is known.
      def upload_many(files, wait: true, **options, &block) # rubocop:todo Metrics/MethodLength
        return super unless wait && files.size > 1

        pending = {}
        results = files.map do |file|
          result = upload(file, wait: false, **options)
          if result.import
            pending[result.import.id] = [file, result]
          else
            yield file, result
          end
          result
        end
        settle_pending(pending, &block)
        results
      end

      def create_file(file) # rubocop:todo Metrics/AbcSize
        display = [file.file_path, "#{StringUtil.checksumify(file.local_checksum.to_s)}..[     ]"]
        return missing_locally(display, "File #{file.file_path} doesn't exist locally!") unless file.exists?

        attempt(display) do
          created = client.create_file(project_id, file.file_path, Pathname(file.file_path), wait: false)
          await_import(display, created.import) { |import| created_label(import) }
        end
      end

      def delete_file(file)
        display = [file.file_path]
        return missing_locally(display, "Master file #{file.file_path} doesn't exist locally!") unless file.exists?

        attempt(display) do
          client.files.delete_file(project_id, file.id)
          Result.new(true, display + [StringUtil.success('OK')])
        end
      end

      # The file and its translations get their new path; no content is sent.
      def rename_file(file, destination)
        display = [file.file_path, "-> #{destination}"]
        attempt(display) do
          retrying_busy { client.files.update_file(project_id, file.id, SDK::Generated::FileUpdate.new(path: destination)) }
          Result.new(true, display + [StringUtil.success('OK')])
        end
      end

      private

      # One line every 30 seconds: CI services stop a job which says nothing for long.
      def report_archive(archive, polls)
        return if archive.status == 'succeeded' || !(polls % 30).zero?

        progress = " #{archive.files_done} of #{archive.files_total} files done." if archive.files_total.to_i.positive?
        puts "WebTranslateIt is building an archive of the files...#{progress}"
      end

      # A file or language locked by a download, export or import answers 409 import_in_progress
      # with a Retry-After: wait that long, twice at most, then give up with the server's message.
      def retrying_busy # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
        tries = 0
        begin
          yield
        rescue SDK::ConflictError => e
          raise unless e.code == 'import_in_progress' && (tries += 1) <= 2 && (e.retry_after || 5) <= client.max_retry_wait

          announce("Another import is running. Will retry in #{(e.retry_after || 5).ceil} seconds.", e.retry_after || 5)
          client.sleeper.call(e.retry_after || 5)
          retry
        end
      end

      # The manifest checksum only describes the file as last generated: a file whose translations
      # moved on (`fresh` false) has to be requested.
      def current?(file)
        file.exists? && file.fresh && !file.remote_checksum.nil? && file.local_checksum == file.remote_checksum.to_s.downcase
      end

      # A path from the server must stay inside the project directory.
      def unsafe_path?(path)
        path.start_with?('/', '\\') || path.match?(/\A[A-Za-z]:/) || path.include?("\0") || path.split(%r{[/\\]}).include?('..')
      end

      def refuse_path(file, display)
        Result.new(false, display + [StringUtil.failure("Refusing to write #{file.file_path}: it is outside the project directory")])
      end

      def write(file, body) # rubocop:todo Metrics/AbcSize, Metrics/MethodLength
        file.make_directory
        directory = File.dirname(file.file_path)
        mode = File.file?(file.file_path) ? File.stat(file.file_path).mode & 0o7777 : 0o666 & ~File.umask
        temp = Tempfile.new(['.wti-', '.tmp'], directory, binmode: true)
        begin
          temp.write(body)
          temp.close
          File.chmod(mode, temp.path)
          File.rename(temp.path, file.file_path)
        ensure
          temp.close!
        end
      end

      def upload_with_label(file, **options)
        unless @label_note_printed
          puts LABEL_NOTE
          @label_note_printed = true
        end
        V1.new(api_key, project_id: project_id).session { |legacy| legacy.upload(file, **options) }
      end

      # Runs a block which returns a Result, and turns what the SDK raises into one.
      def attempt(display)
        yield
      rescue SDK::ImportFailedError => e
        import_failed(display, e.import)
      rescue SDK::WaitTimeoutError
        Result.new(false, display + [StringUtil.failure('not pushed: another import is still running, try again')])
      rescue SDK::Error => e
        translation_skipped?(e) ? Result.new(true, display + [StringUtil.success(SKIP_NOTE)]) : failure(e, display)
      rescue SystemCallError, IOError => e
        Result.new(false, display + [StringUtil.failure("An error occured: #{e.message}")])
      end

      # Markdown, HTML and plain text files are translated as a whole: only their source can be pushed.
      def translation_skipped?(error)
        error.is_a?(SDK::InvalidRequestError) && error.code == 'target_upload_not_allowed'
      end

      def failure(error, display)
        message = V2Errors.message(error, debug: WebTranslateIt::Connection.debug)
        raise Error, message if V2Errors.fatal?(error)

        Result.new(false, display + [StringUtil.failure(message)])
      end

      def missing_locally(display, message)
        Result.new(true, display + [StringUtil.failure(message)])
      end

      def pushed(file, display, result, wait)
        return Result.new(true, display + [StringUtil.success('Skipped')]) if result.status == :unchanged
        return Result.new(true, display + [StringUtil.success("Accepted (import #{result.import.id})")], nil, result.import) unless wait

        await_import(display, result.import) { |import| import_summary(file, import) }
      end

      # Waits for one import. The block names what it did. An import which does not end in time is
      # reported, not failed: its outcome is not known.
      def await_import(display, import)
        return Result.new(true, display + [StringUtil.success('Created')]) unless import

        done = client.wait_for_import(project_id, import.id)
        Result.new(true, display + [StringUtil.success(yield(done))])
      rescue SDK::WaitTimeoutError
        outcome_unknown(display, import)
      end

      def import_summary(file, import)
        return "OK (#{import.translations_saved.to_i} translations saved)" if file.master_id

        obsolete = import.segments_obsoleted.to_i
        "OK (#{import.segments_created.to_i} segments added, #{import.segments_updated.to_i} updated#{", #{obsolete} obsolete" if obsolete.positive?})"
      end

      def created_label(import)
        import ? "Created (#{import.segments_created.to_i} segments)" : 'Created'
      end

      def import_failed(display, import)
        issues = import.errors.map { |issue| issue.line ? "line #{issue.line}: #{issue.message}" : issue.message }
        Result.new(false, display + [StringUtil.failure('Import failed')], issues)
      end

      def outcome_unknown(display, import)
        Result.new(true, display + [StringUtil.success("outcome unknown (import #{import&.id} still running)")])
      end

      # The upload was accepted, but the server does not say what became of it.
      def outcome_unreadable(error, display, import)
        message = V2Errors.message(error, debug: WebTranslateIt::Connection.debug)
        raise Error, message if V2Errors.fatal?(error)

        Result.new(false, display + [StringUtil.failure("outcome unknown (import #{import.id}): #{message}")])
      end

      # Many imports take longer to get through the server's queue.
      def batch_timeout(count)
        count.clamp(300, MAX_WAIT)
      end

      # Waits for the queued imports together, and settles each file's Result as its import ends.
      def settle_pending(pending, &) # rubocop:todo Metrics/AbcSize, Metrics/MethodLength
        return if pending.empty?

        client.wait_for_imports(project_id, pending.keys, timeout: batch_timeout(pending.size)) do |import|
          file, result = pending.delete(import.id)
          settle(file, result, import)
          yield file, result
        end
      rescue SDK::WaitTimeoutError
        abandon(pending) { |result, display| outcome_unknown(display, result.import) }
        pending.each_value(&)
      rescue SDK::NotFoundError # the other imports have ended
        abandon(pending) { |result, display| Result.new(false, display + [StringUtil.failure("import #{result.import.id} is gone: the file was deleted")]) }
        pending.each_value(&)
      rescue SDK::Error => e
        abandon(pending) { |result, display| outcome_unreadable(e, display, result.import) }
        pending.each_value(&)
      end

      def settle(file, result, import)
        display = result.output.first(2)
        outcome = if import.status == SDK::Generated::ImportStatus::FAILED
          import_failed(display, import)
        else
          Result.new(true, display + [StringUtil.success(import_summary(file, import))])
        end
        result.success = outcome.success
        result.output = outcome.output
        result.notes = outcome.notes
        result.import = nil
      end

      # Rewrites the Results of imports which did not end.
      def abandon(pending)
        pending.each_value do |_file, result|
          outcome = yield result, result.output.first(2)
          result.success = outcome.success
          result.output = outcome.output
        end
      end

    end

  end

end
