# frozen_string_literal: true

module WebTranslateIt

  module Commands

    class Add < Base

      def call
        require_parameters!(
          min: 1,
          error: 'Error: You must provide the path to the master file to add.',
          usage: 'wti add path/to/master_file_1 path/to/master_file_2 ...'
        )
        complete_success = true
        with_connection do |conn|
          complete_success = add_files(conn)
        end
        complete_success
      end

      private

      def add_files(conn)
        to_add = new_master_files
        if to_add.empty?
          puts 'No new master file to add.'
          return true
        end
        to_add.all? { |param| create_file(param, conn) }
      end

      # API v1 takes the path with its spaces escaped, API v2 as it is.
      def create_file(param, conn)
        path = conn.api_version == 1 ? param.gsub(/ /, '\\ ') : param
        file = TranslationFile.new(nil, path, nil, configuration.api_key, digest: conn.digest)
        result = file.create(conn)
        puts StringUtil.array_to_columns(result.output)
        result.success
      end

      def new_master_files
        existing = configuration.files_for(locale: configuration.source_locale)
                                .to_set { |file| File.expand_path(file.file_path) }
        parameters.reject { |param| existing.include?(File.expand_path(param)) }
      end

    end

  end

end
