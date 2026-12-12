# frozen_string_literal: true

module WebTranslateIt

  module Backend

    # API v1: legacy project API keys (and `wti_` tokens forced onto v1), through Net::HTTP.
    # Without a connection, a backend can only answer `project_info`, `stats` and `session`;
    # the other operations need the one `session` yields.
    class V1 < Base # rubocop:todo Metrics/ClassLength

      def initialize(api_key = nil, project_id: nil, connection: nil)
        super(api_key)
        @project_id = project_id
        @connection = connection
      end

      def api_version
        1
      end

      # Opens a keep-alive connection and yields a backend which uses it. Returns the block's value.
      def session
        result = nil
        WebTranslateIt::Connection.new(api_key) do |connection|
          result = yield self.class.new(api_key, project_id: @project_id, connection: connection)
        end
        result
      end

      def project_info
        JSON.parse(WebTranslateIt::Project.fetch_info(api_key))['project']
      end

      def stats(file_id)
        JSON.parse(WebTranslateIt::Project.fetch_stats(api_key, file_id))
      end

      # The zip archive of the project, or of one locale: the API takes no more.
      def archive(locales)
        WebTranslateIt::Project.fetch_zip(@connection, locale: locales&.first)
      end

      # Fetch a language file. A file which is up to date is skipped, unless forced.
      def download(file, force: false)
        return file.skipped unless file.outdated?(force)

        file.make_directory
        with_display(file.display_columns) do
          response = @connection.get(api_url(file))
          File.open(file.file_path, 'wb') { |io| io << response.body } if response.code.to_i == 200
          response
        end
      end

      def remote_content(file)
        response = @connection.get(api_url(file))
        response.body if response.code.to_i == 200
      end

      # Update a language file by performing a PUT request. The request might or might not
      # eventually be acted upon: language file imports are handled by background processing,
      # so `wait` has no meaning here.
      def upload(file, merge: false, ignore_missing: false, label: nil, minor_changes: false, force: false, rename_others: false, destination_path: nil, wait: true) # rubocop:todo Lint/UnusedMethodArgument, Metrics/AbcSize, Metrics/MethodLength
        display = [file.file_path, "#{StringUtil.checksumify(file.local_checksum.to_s)}..#{StringUtil.checksumify(file.remote_checksum.to_s)}"]
        if File.exist?(file.file_path)
          if force || (file.remote_checksum != file.local_checksum)
            File.open(file.file_path) do |io|
              params = [
                ['merge', merge.to_s],
                ['ignore_missing', ignore_missing.to_s],
                ['label', label.to_s],
                ['minor_changes', minor_changes.to_s],
                ['rename_others', rename_others.to_s],
                ['file', io]
              ]
              params += [['name', destination_path]] unless destination_path.nil?
              return with_display(display, strict: !destination_path.nil?) do
                @connection.put(api_url(file)) { |req| req.set_form params, 'multipart/form-data' }
              end
            end
          else
            display.push StringUtil.success('Skipped')
          end
        else
          display.push StringUtil.failure("Can't push #{file.file_path}. File doesn't exist locally.")
          return Result.new(destination_path.nil?, display) # nothing was renamed
        end
        Result.new(true, display)
      end

      # Create a master language file by performing a POST request.
      def create_file(file) # rubocop:todo Metrics/MethodLength, Metrics/AbcSize
        display = [file.file_path, "#{StringUtil.checksumify(file.local_checksum.to_s)}..[     ]"]
        if File.exist?(file.file_path)
          File.open(file.file_path) do |io|
            params = [['name', file.file_path], ['file', io]]
            return with_display(display) do
              @connection.post("#{project_path}/files") { |req| req.set_form params, 'multipart/form-data' }
            end
          end
        else
          display.push StringUtil.failure("File #{file.file_path} doesn't exist locally!")
        end
        Result.new(true, display)
      end

      # Delete a master language file by performing a DELETE request.
      def delete_file(file)
        display = [file.file_path]
        if File.exist?(file.file_path)
          with_display(display) { @connection.delete("#{project_path}/files/#{file.id}") }
        else
          display.push StringUtil.failure("Master file #{file.file_path} doesn't exist locally!")
          Result.new(true, display)
        end
      end

      # v1 renames a file by pushing it again under another name.
      def rename_file(file, destination)
        upload(file, force: true, rename_others: true, destination_path: destination)
      end

      def add_locale(code)
        change_locales { WebTranslateIt::Project.create_locale(@connection, code) }
      end

      def remove_locale(code)
        change_locales { WebTranslateIt::Project.delete_locale(@connection, code) }
      end

      private

      def project_path
        @project_id ? "/api/projects/#{@project_id}" : WebTranslateIt::Connection.project_path
      end

      def api_url(file)
        "#{project_path}/files/#{file.id}/locales/#{file.locale}"
      end

      def change_locales
        yield
        Result.new(true, [])
      rescue StandardError => e
        Result.new(false, [StringUtil.failure(e.message)])
      end

      # An answer which is an error is shown, and is a success all the same unless `strict`.
      def with_display(display, strict: false)
        response = nil
        Concurrency.with_retries do
          response = yield
          display.push HttpResponse.status_label(response)
        end
        Result.new(!strict || response.code.to_i < 400, display)
      rescue StandardError => e
        display.push StringUtil.failure("An error occured: #{e.message}")
        Result.new(false, display)
      end

    end

  end

end
