# frozen_string_literal: true

module WebTranslateIt

  # The two ways of talking to WebTranslateIt: API v1 (legacy project API keys) and API v2
  # (`wti_` API tokens, through the Ruby SDK). The commands only know this interface.
  #
  #   Backend.for(api_key, project_id:)  # picks the backend for a credential
  #   backend.session { |b| ... }        # yields a backend ready for requests (a keep-alive connection on v1)
  #
  # Every backend answers:
  #
  #   api_version, digest, project_id, lazy_manifest?, supports?(feature)
  #   project_info                        # {'name', 'source_locale' => {'code'}, 'target_locales' => [{'code'}], ...}
  #   files(locale:, paths:)              # TranslationFile objects (API v2 only: v1 lists them in project_info)
  #   download(file, force:)              # Result
  #   upload(file, **options)             # Result
  #   upload_many(files, **options)       # yields file and Result, returns the Results
  #   create_file(file), delete_file(file), rename_file(file, path)   # Result
  #   add_locale(code), remove_locale(code)                           # Result
  #   remote_content(file)                # the file's bytes, or nil
  #   stats(file_id)                      # {locale => {'count_strings' => n, ...}} as API v1 shaped it
  #   outdated?(file, force:)             # whether the local file has to be fetched
  #   archive(locales)                    # the bytes of a zip with the files of these locales, nil for the whole project;
  #                                       # answers nil when there is none to be had (API v2 only)
  #   save(file, content)                 # writes a file taken out of an archive; Result
  module Backend

    # An error to show to the user as one line, without a stack trace.
    class Error < StandardError; end

    # What a command prints for one file: `output` is the columns of the line, `notes` extra
    # lines below it (import errors), `import` the queued import, when there is one.
    Result = Struct.new(:success, :output, :notes, :import)

    API_VERSION_VARIABLE = 'WTI_API_VERSION'
    VERSIONS = %w[1 2].freeze
    TOKEN_PREFIX = 'wti_'

    # The backend for a credential: API v2 for a `wti_` API token, API v1 for anything else.
    # `WTI_API_VERSION` (or `api_version:` in `.wti`, passed as `api_version`) forces one;
    # the environment variable wins.
    def self.for(api_key, project_id: nil, api_version: nil, **)
      if version_for(api_key, api_version) == 2
        require 'web_translate_it/backend/v2'
        V2.new(api_key, project_id: project_id, **)
      else
        V1.new(api_key)
      end
    end

    def self.version_for(api_key, configured = nil)
      forced = ENV.fetch(API_VERSION_VARIABLE, '').strip
      forced = configured.to_s.strip if forced.empty?
      return api_key.to_s.start_with?(TOKEN_PREFIX) ? 2 : 1 if forced.empty?
      raise Error, "#{API_VERSION_VARIABLE} (or api_version in .wti) must be 1 or 2, got `#{forced}`." unless VERSIONS.include?(forced)
      raise Error, 'API v2 needs an API token (wti_…). Create one in Project settings → API (or Account settings → API tokens).' if forced == '2' && !api_key.to_s.start_with?(TOKEN_PREFIX)

      forced.to_i
    end

    # A backend for code which still hands over an open connection (`file.fetch(connection)`).
    def self.wrap(connection_or_backend)
      return connection_or_backend if connection_or_backend.is_a?(Base)

      V1.new(nil, connection: connection_or_backend)
    end

    # What both backends share.
    class Base

      attr_reader :api_key

      # Why the last `remote_content` found nothing, when the backend knows.
      attr_reader :last_error

      def initialize(api_key = nil)
        @api_key = api_key
      end

      # The checksum class files are compared with, or nil for the default (SHA-1).
      def digest
        nil
      end

      def project_id
        nil
      end

      def lazy_manifest?
        false
      end

      # :shared_archive   one archive holds any number of locales, and a file it lacks can be fetched on its own
      def supports?(_feature)
        false
      end

      def outdated?(file, force: false)
        file.outdated?(force)
      end

      def save(file, content)
        file.save(content)
      end

      # Uploads the files one after the other, yielding each file with its Result.
      def upload_many(files, **options)
        files.map do |file|
          result = upload(file, **options)
          yield file, result
          result
        end
      end

    end

  end

end

require 'web_translate_it/backend/v1'
