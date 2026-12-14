# frozen_string_literal: true

module WebTranslateIt

  module Commands

    class Rmlocale < Base

      def call
        require_parameters!(
          min: 1,
          error: 'Error: You must provide the locale code to remove.',
          usage: 'wti rmlocale fr es ...'
        )
        parameters.map { |param| remove_locale(param) }.all?
      end

      private

      def remove_locale(param)
        return true unless Prompt.ask_yes_no("Are you certain you want to delete the locale #{param.upcase}?\nThis will also delete its files and translations.", false)

        print StringUtil.success("Deleting locale #{param.upcase}... ")
        result = with_connection { |backend| backend.remove_locale(param) }
        puts(result.success ? 'Done.' : result.output.last)
        result.success
      end

    end

  end

end
