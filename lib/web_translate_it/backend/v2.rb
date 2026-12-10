# frozen_string_literal: true

require 'digest/md5'
require 'webtranslateit/sdk'
require 'web_translate_it/backend/v2_errors'
require 'web_translate_it/backend/v2_transfers'

module WebTranslateIt

  module Backend

    # API v2: `wti_` API tokens, through the Ruby SDK (webtranslateit-sdk). Files are listed
    # through the file manifest, one locale at a time, and compared by MD5.
    class V2 < Base # rubocop:todo Metrics/ClassLength

      include V2Transfers

      STATS_FIELDS = {
        'count_strings' => :total,
        'count_strings_to_translate' => :untranslated,
        'count_strings_to_proofread' => :unproofread,
        'count_strings_to_verify' => :unverified,
        'count_strings_done' => :proofread
      }.freeze

      INFO_CACHE = {} # rubocop:disable Style/MutableConstant

      # `client_options` reach SDK::Client.new, to replace its sleeper in tests for instance.
      # `info_ttl` keeps the project's name and locales for that many seconds, across backends of the
      # process (AutoFetch builds one per request).
      def initialize(api_key, project_id: nil, client_options: {}, info_ttl: 0)
        super(api_key)
        @info_ttl = info_ttl
        @project_id = project_id.nil? ? nil : Integer(project_id)
        @client_options = client_options
      end

      def api_version
        2
      end

      def digest
        Digest::MD5
      end

      def lazy_manifest?
        true
      end

      # A file can wait for its import together with the other files pushed in the same run.
      def supports?(feature)
        feature == :batch_wait
      end

      # One SDK client serves every thread.
      def session
        client
        yield self
      end

      def client
        @client ||= SDK::Client.new(token: api_key, **client_defaults, **@client_options)
      end

      # The project id from the configuration, or the one the token belongs to.
      def project_id
        @project_id ||= resolve_project_id
      end

      # Like API v1, the target locales include the source locale.
      def project_info
        @project_info ||= cached_info { guard { load_project_info } }
      end

      # Every file of a locale, or of every locale, from the manifest; or, with `paths`, the files
      # at those paths.
      def files(locale: nil, paths: nil)
        return [] if locale && !locale_codes.include?(locale) # the API refuses a locale the project doesn't have

        guard { paths ? files_at(paths) : manifest(locale) }
      end

      # The counts of API v2 under the names API v1 gave them, so `wti status` reads both alike.
      def stats(file_id)
        stats = guard { client.projects.get_project_stats(project_id, file_id ? {file_id: file_id} : {}) }
        stats.data.to_h do |entry|
          [entry.locale_code, STATS_FIELDS.transform_values { |name| entry.segments.public_send(name) }]
        end
      end

      def add_locale(code)
        change_locales { client.locales.create_locale(project_id, SDK::Generated::LocaleCreate.new(code: code)) }
      end

      def remove_locale(code)
        change_locales { retrying_busy { client.locales.delete_locale(project_id, code) } }
      end

      private

      def client_defaults
        {debug: WebTranslateIt::Connection.debug ? true : false, user_agent: "wti/#{Util.version}", on_retry: method(:report_retry), proxy: proxy_from_env}
      end

      # Net::HTTP picks `http_proxy` up for the v1 connection, whatever the scheme. Faraday only looks at
      # `http_proxy` for http URLs, so it is passed explicitly unless `https_proxy` is set.
      def proxy_from_env
        return nil if %w[https_proxy HTTPS_PROXY].any? { |name| !ENV.fetch(name, '').empty? }

        proxy = ENV.fetch('http_proxy', '')
        proxy.empty? ? nil : proxy
      end

      def report_retry(wait:, error:, **)
        message = case error
        when SDK::RateLimitError then 'Rate limited'
        when SDK::ServerError then "Server unavailable (HTTP #{error.status})"
        when SDK::ConflictError then 'The file is still being imported'
        end
        announce("#{message}. Will retry in #{wait.ceil} seconds.", wait) if message
      end

      # Says what is being waited for, when it takes a while.
      def announce(message, wait)
        puts message if wait > 2
      end

      def locale_codes
        project_info['target_locales'].map { |locale| locale['code'] }
      end

      def load_project_info
        project = client.projects.get_project(project_id)
        locales = client.paginate(:locales, :list_locales, project_id: project.id).to_a
        {
          'name' => project.name,
          'source_locale' => {'code' => project.source_locale_code},
          'target_locales' => locales.map { |locale| {'code' => locale.code} },
          'file_count' => project.file_count
        }
      end

      def cached_info
        key = [api_key, @project_id]
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        entry = INFO_CACHE[key]
        if @info_ttl.positive? && entry && now - entry[:at] < @info_ttl
          @project_id ||= entry[:project_id]
          return entry[:info]
        end

        info = yield
        INFO_CACHE[key] = {at: now, info: info, project_id: project_id} if @info_ttl.positive?
        info
      end

      def guard
        yield
      rescue SDK::Error => e
        raise Error, V2Errors.message(e, debug: WebTranslateIt::Connection.debug)
      end

      def resolve_project_id
        token = guard { client.tokens.get_token }
        return token.owner_id if token.owner_type == 'project'

        raise Error, organization_token_message
      end

      def organization_token_message
        projects = guard { client.paginate(:projects, :list_projects).to_a }
        setting = WebTranslateIt::Connection.hint_without_config_file ? '`WTI_PROJECT_ID`' : '`project_id` in .wti (or `WTI_PROJECT_ID`)'
        lines = projects.map { |project| "  #{project.id}  #{project.name}#{'  (API tokens not enabled)' unless project.api_tokens_enabled}" }
        ["This is an organization token: it can reach several projects. Set #{setting} to the numeric id of one of them:", *lines].join("\n")
      end

      def source_locale_code
        project_info['source_locale']['code']
      end

      def manifest(locale)
        query = locale ? {locale: locale} : {}
        client.paginate(:files, :list_file_manifest, project_id: project_id, limit: 1000, **query)
              .map { |entry| TranslationFile.from_manifest(entry, api_key) }
      end

      # Source files are found by path directly. A path which is not a source file (a translation,
      # or a typo) means reading the whole manifest.
      def files_at(paths) # rubocop:todo Metrics/AbcSize
        found = paths.flat_map { |path| client.files.list_files(project_id, path: path).data }.map { |source| source_file(source) }
        missing = paths - found.map(&:file_path)
        missing.empty? ? found : found + manifest(nil).select { |file| missing.include?(file.file_path) }
      end

      def source_file(source)
        TranslationFile.new(source.id, source.path, source_locale_code, api_key, fresh: true, digest: digest)
      end

      def change_locales
        yield
        Result.new(true, [])
      rescue SDK::Error => e
        failure(e, [])
      end

    end

  end

end
