# frozen_string_literal: true

module WebTranslateIt

  module Commands

    class Base

      attr_accessor :configuration, :command_options, :parameters

      def initialize(configuration, command_options, parameters)
        self.configuration = configuration
        self.command_options = command_options
        self.parameters = parameters
        $stdout.sync = true
      end

      def call
        raise NotImplementedError, "#{self.class.name} must implement #call"
      end

      protected

      def require_parameters!(error:, usage:, min: 0, max: nil)
        return if parameters.size >= min && (max.nil? || parameters.size <= max)

        puts StringUtil.failure(error)
        puts "Usage: #{usage}"
        exit 1
      end

      # Yields the backend of the project (see Backend), over a connection ready for requests,
      # and returns the block's value.
      def with_connection(&)
        configuration.backend.session(&)
      end

      # API v2 finds a translation at its path too, with the id of its source file: deleting or
      # renaming that id would act on the source and on every language. Says so, and returns whether
      # there was any.
      def translations?(files) # rubocop:todo Metrics/AbcSize
        return false unless configuration.backend.api_version == 2

        translations = files.select(&:master_id)
        translations.each do |file|
          source = configuration.files.find { |candidate| candidate.master_id.nil? && candidate.id == file.master_id }
          puts StringUtil.failure("#{file.file_path} is a translation of #{source ? source.file_path : "file #{file.master_id}"}; run the command on the source file")
        end
        translations.any?
      end

      def run_hook(hook_command, label)
        return unless hook_command

        output = `#{hook_command}`
        if $CHILD_STATUS.success?
          puts output
        else
          abort "Error: #{label} command exited with: #{output}"
        end
      end

      def warn_unknown_locales(locales)
        locales.each do |locale|
          puts "Locale #{locale} doesn't exist -- `wti addlocale #{locale}` to add it." unless configuration.target_locales.include?(locale)
        end
        locales
      end

    end

  end

end
