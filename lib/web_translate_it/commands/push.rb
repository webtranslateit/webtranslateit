# frozen_string_literal: true

module WebTranslateIt

  module Commands

    class Push < Base

      def call
        complete_success = true
        run_hook(configuration.before_push, 'before_push')
        with_connection do |backend|
          fetch_locales.each do |locale|
            complete_success = false unless push_files(files_to_push(locale), backend)
          end
        end
        run_hook(configuration.after_push, 'after_push')
        complete_success
      end

      private

      def files_to_push(locale)
        parameters.any? ? configuration.files_for(paths: parameters) : configuration.files_for(locale: locale)
      end

      def push_files(files, backend) # rubocop:todo Naming/PredicateMethod
        puts "Couldn't find any local files registered on WebTranslateIt to push." if files.empty?
        # every file is uploaded, even after a failure
        backend.upload_many(files, **upload_options) { |_file, result| print_result(result) }.all?(&:success)
      end

      # `command_options[:wait]`, not `.wait`: Optimist's option hash falls back to `method_missing`.
      # Only API v2 waits for the import to end; API v1 just queues it.
      def upload_options
        {
          merge: command_options[:merge], ignore_missing: command_options.ignore_missing, label: command_options.label,
          minor_changes: command_options[:minor], force: command_options.force, wait: command_options[:wait] != false
        }
      end

      def print_result(result)
        puts StringUtil.array_to_columns(result.output)
        result.notes&.each { |note| puts "    #{note}" }
      end

      def fetch_locales
        if command_options.locale
          warn_unknown_locales(command_options.locale.split)
        elsif command_options.target
          configuration.target_locales - [configuration.source_locale]
        else
          [configuration.source_locale]
        end
      end

    end

  end

end
