# frozen_string_literal: true

module WebTranslateIt

  # Handles the configuration of your project, both via the the configuration file
  # and via the API.
  # Implementation example, assuming you have a valid .wti file:
  #
  #   configuration = WebTranslateIt::Configuration.new
  #
  class Configuration # rubocop:todo Metrics/ClassLength

    attr_accessor :path, :api_key, :source_locale, :target_locales, :ignore_locales, :needed_locales, :logger, :before_pull, :after_pull, :before_push, :after_push, :project_name, :path_to_config_file, :ignore_files
    attr_writer :files

    # Load configuration file from the path.
    # `project_cache_ttl` keeps the project's locales for that many seconds between configurations of the
    # same process, with API v2 (the rack middleware builds one per request).
    def initialize(root_path = Dir.pwd, path_to_config_file = '.wti', project_cache_ttl: 0) # rubocop:todo Metrics/AbcSize, Metrics/MethodLength
      @project_cache_ttl = project_cache_ttl
      self.path_to_config_file = path_to_config_file
      self.path           = root_path
      self.logger         = logger
      if File.exist?(File.expand_path(path_to_config_file, path))
        load_project_id
        self.api_key        = ENV.fetch('WTI_PROJECT_API_KEY') { configuration['api_key'] }
        @api_version        = configuration['api_version']
        self.before_pull    = configuration['before_pull']
        self.after_pull     = configuration['after_pull']
        self.before_push    = configuration['before_push']
        self.after_push     = configuration['after_push']
        self.ignore_files   = configuration['ignore_files']
        load_project_data
      else
        puts StringUtil.failure("\nNo configuration file found in #{File.expand_path(path_to_config_file, path)}")
        exit(1)
      end
    end

    # Reload project data
    #
    def reload
      load_project_data
    end

    # The API the project is reached through: API v2 for a `wti_` API token, API v1 otherwise.
    # `WTI_API_VERSION` or `api_version:` in the configuration file override that.
    def backend
      @backend ||= Backend.for(api_key, project_id: Connection.project_id, api_version: @api_version, info_ttl: @project_cache_ttl.to_i)
    end

    # The project files. With API v2 they are read from the manifest, all locales at once.
    def files
      load_manifest(nil) if lazy_manifest? && !@all_locales_loaded
      @files
    end

    # Returns the source locale from the Project API.
    def source_locale_from_project(project)
      project['source_locale']['code']
    end

    # Returns the target locales from the Project API.
    def target_locales_from_project(project)
      project['target_locales'].map { |locale| locale['code'] }
    end

    # Set the project files from the Project API.
    # Implementation example:
    #
    #   configuration = WebTranslateIt::Configuration.new
    #   files = configuration.files # returns an array of TranslationFile
    def files_from_project(project) # rubocop:todo Metrics/AbcSize, Metrics/MethodLength
      array_files = []
      project['project_files'].each do |project_file|
        if project_file['name'].nil? || (project_file['name'].strip == '')
          puts "File #{project_file['id']} not set up"
        elsif ignore_files&.any? { |glob| File.fnmatch(glob, project_file['name']) }
          puts "Ignoring #{project_file['name']}"
        else
          array_files.push TranslationFile.from_api(project_file, api_key)
        end
      end
      array_files
    end

    # Returns an array of locales to ignore from the configuration file, if set.
    def locales_to_ignore(configuration)
      Array(configuration['ignore_locales']).map(&:to_s)
    end

    # Returns an array of locales to specifically pull from the configuration file, if set
    def locales_needed(configuration)
      Array(configuration['needed_locales']).map(&:to_s)
    end

    # Return files filtered by locale or exact paths, sorted by file_path.
    # With API v2 only what is asked for is read: one locale's manifest, or the paths.
    def files_for(locale: nil, paths: [])
      result = if paths.any?
        files_at(paths)
      elsif locale
        load_manifest(locale) if lazy_manifest?
        @files.select { |f| f.locale == locale }
      else
        files.dup
      end
      result.sort_by(&:file_path)
    end

    # Return target files that belong to a given master file.
    def target_files_for(master_file)
      files.select { |f| f.master_id == master_file.id }
    end

    # Convenience method which returns the endpoint for fetching a list of locales for a project.
    def api_url
      Connection.project_path
    end

    # Returns a logger. If RAILS_DEFAULT_LOGGER is defined, use it, else, define a new logger.
    def logger
      if defined?(Rails.logger)
        Rails.logger
      elsif defined?(RAILS_DEFAULT_LOGGER)
        RAILS_DEFAULT_LOGGER
      end
    end

    def configuration
      @configuration ||= YAML.safe_load(rendered_configuration)
    end

    private

    # Fails early, with a clear message, on a project id that is not numeric.
    def load_project_id
      ProjectIdText.validate!(rendered_configuration)
      Connection.project_id = configuration['project_id']
      Connection.project_id
    rescue ArgumentError => e
      abort StringUtil.failure("\n#{e.message}")
    end

    def rendered_configuration
      @rendered_configuration ||= parse_erb_in_configuration
    end

    def load_project_data # rubocop:todo Metrics/AbcSize
      project = backend.project_info
      self.ignore_locales = locales_to_ignore(configuration)
      self.needed_locales = locales_needed(configuration)
      reset_manifest
      self.files          = backend.lazy_manifest? ? [] : files_from_project(project)
      self.source_locale  = source_locale_from_project(project)
      self.target_locales = target_locales_from_project(project)
      self.project_name   = project['name']
    end

    def lazy_manifest?
      @lazy_manifest
    end

    def reset_manifest
      @lazy_manifest = backend.lazy_manifest?
      @loaded_locales = []
      @all_locales_loaded = false
      @looked_up = {}
    end

    # Reads the manifest of one locale (or of all of them) once.
    def load_manifest(locale)
      return if @all_locales_loaded || @loaded_locales.include?(locale)

      entries = reject_ignored(backend.files(locale: locale))
      if locale
        @loaded_locales.push(locale)
        @files = (@files + entries).uniq { |file| [file.id, file.locale] }
      else
        @all_locales_loaded = true
        @files = entries
      end
    end

    # Files at these paths: the ones already read, then the API for the others (API v2).
    # What was asked for is remembered, found or not, so that a command looking the same paths up for
    # several locales asks once.
    def files_at(paths)
      known = @files.select { |f| paths.include?(f.file_path) }
      missing = paths - known.map(&:file_path)
      return known if missing.empty? || !lazy_manifest? || @all_locales_loaded

      lookup_paths(missing.uniq)
      known + missing.flat_map { |path| looked_up[path] }
    end

    def looked_up
      @looked_up ||= {}
    end

    def lookup_paths(paths)
      asked = paths.reject { |path| looked_up.key?(path) }
      return if asked.empty?

      found = reject_ignored(backend.files(paths: asked))
      asked.each { |path| looked_up[path] = found.select { |file| file.file_path == path } }
    end

    def reject_ignored(manifest_files)
      manifest_files.reject do |file|
        ignored = ignore_files&.any? { |glob| File.fnmatch(glob, file.file_path) }
        puts "Ignoring #{file.file_path}" if ignored
        ignored
      end
    end

    def parse_erb_in_configuration
      ERB.new(File.read(File.expand_path(path_to_config_file, path))).result
    end

  end

end
