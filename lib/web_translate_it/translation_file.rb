# frozen_string_literal: true

module WebTranslateIt

  # A TranslationFile is the representation of a master language file
  # on Web Translate It.
  #
  # This class allows to manipulate TranslationFiles, more specifically upload and download them.
  # If you pass a Locale to the master language file you will be able to
  # manipulate a _target_ language file.
  class TranslationFile

    attr_accessor :id, :file_path, :locale, :api_key, :updated_at, :remote_checksum, :master_id, :fresh, :digest

    Result = Backend::Result

    def self.from_api(project_file, api_key)
      new(
        project_file['id'],
        project_file['name'],
        project_file['locale_code'],
        api_key,
        updated_at: project_file['updated_at'],
        remote_checksum: project_file['hash_file'],
        master_id: project_file['master_project_file_id'],
        fresh: project_file['fresh']
      )
    end

    # A file as the API v2 manifest lists it: `file_id` is always the source file, and the
    # checksum is an MD5. `up_to_date` false means the checksum is stale.
    def self.from_manifest(entry, api_key)
      new(
        entry.file_id,
        entry.path,
        entry.locale_code,
        api_key,
        updated_at: entry.content_changed_at,
        remote_checksum: entry.checksum,
        master_id: entry.source ? nil : entry.file_id,
        fresh: entry.up_to_date,
        digest: Digest::MD5
      )
    end

    def initialize(id, file_path, locale, api_key, updated_at: nil, remote_checksum: '', master_id: nil, fresh: nil, digest: nil)
      self.id         = id
      self.file_path  = file_path
      self.locale     = locale
      self.api_key    = api_key
      self.updated_at = updated_at
      self.remote_checksum = remote_checksum
      self.master_id  = master_id
      self.fresh      = fresh
      self.digest     = digest
    end

    # Fetch a language file.
    # By default it will make a conditional GET Request, using the `If-Modified-Since` tag.
    # You can force the method to re-download your file by passing `true` as a second argument
    #
    # Example of implementation:
    #
    #   configuration = WebTranslateIt::Configuration.new
    #   file = configuration.files.first
    #   file.fetch # the first time, will return the content of the language file with a status 200 OK
    #   file.fetch # returns nothing, with a status 304 Not Modified
    #   file.fetch(true) # force to re-download the file, will return the content of the file with a 200 OK
    #
    def fetch(connection, force = false)
      Backend.wrap(connection).download(self, force: force)
    end

    # Write a language file taken out of a project archive, as downloaded by
    # `wti pull --zip`. `content` is nil when the archive didn't carry the file,
    # which happens when it was deleted between listing the project and
    # downloading the archive.
    def save(content)
      return failed('Missing from archive') if content.nil?

      make_directory
      File.open(file_path, 'wb') { |file| file << content }
      Result.new(true, display_columns.push(StringUtil.success('OK')))
    rescue StandardError => e
      failed("An error occured: #{e.message}")
    end

    # The result of a file which could not be written.
    def failed(message)
      Result.new(false, display_columns.push(StringUtil.failure(message)))
    end

    # Whether the local file is missing or differs from the copy on WebTranslateIt.
    def outdated?(force = false)
      !File.exist?(file_path) || force || remote_checksum != local_checksum
    end

    # The result of leaving an already up-to-date file alone.
    def skipped
      Result.new(true, display_columns.push(StringUtil.success('Skipped')))
    end

    def fetch_remote_content(connection)
      Backend.wrap(connection).remote_content(self)
    end

    # Update a language file to Web Translate It by performing a PUT Request.
    #
    # Example of implementation:
    #
    #   configuration = WebTranslateIt::Configuration.new
    #   locale = configuration.locales.first
    #   file = configuration.files.first
    #   file.upload # should respond the HTTP code 202 Accepted
    #
    # Note that the request might or might not eventually be acted upon, as it might be disallowed when processing
    # actually takes place. This is due to the fact that language file imports are handled by background processing.
    def upload(connection, **)
      Backend.wrap(connection).upload(self, **)
    end

    # Create a master language file to Web Translate It by performing a POST Request.
    #
    # Example of implementation:
    #
    #   configuration = WebTranslateIt::Configuration.new
    #   file = TranslationFile.new(nil, file_path, nil, configuration.api_key)
    #   file.create(http_connection) # should respond the HTTP code 201 Created
    #
    # Note that the request might or might not eventually be acted upon, as it might be disallowed when processing
    # actually takes place. This is due to the fact that language file imports are handled by background processing.
    #
    def create(connection)
      Backend.wrap(connection).create_file(self)
    end

    # Delete a master language file from Web Translate It by performing a DELETE Request.
    #
    def delete(connection)
      Backend.wrap(connection).delete_file(self)
    end

    # Give a master language file a new path, together with its target files.
    def rename(connection, destination)
      Backend.wrap(connection).rename_file(self, destination)
    end

    def exists?
      File.exist?(file_path)
    end

    # The checksum of the local file, with the algorithm of the API the file comes from:
    # SHA-1 for API v1, MD5 for API v2. Empty when the file can't be read.
    def local_checksum
      return digest.file(file_path).hexdigest if digest

      Digest::SHA1.hexdigest(File.read(file_path))
    rescue StandardError => _e
      ''
    end

    # The local and remote checksums, as shown in the second column of a push or pull line.
    def checksum_display
      "#{StringUtil.checksumify(local_checksum.to_s)}..#{StringUtil.checksumify(remote_checksum.to_s)}"
    end

    # The first two columns of a pull or push line: the file path, prefixed with
    # a star when its translations are not up to date, and the local and remote
    # checksums.
    def display_columns
      [fresh ? file_path : "*#{file_path}", checksum_display]
    end

    def make_directory
      dir = File.dirname(file_path)
      FileUtils.mkpath(dir) unless File.exist?(file_path) || dir == '.'
    end

  end

end
