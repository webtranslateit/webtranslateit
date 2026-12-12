# frozen_string_literal: true

module WebTranslateIt

  module Commands

    class Addlocale < Base

      def call
        require_parameters!(
          min: 1,
          error: 'Locale code missing.',
          usage: 'wti addlocale fr es ...'
        )
        parameters.map { |param| add_locale(param) }.all?
      end

      private

      def add_locale(param)
        print StringUtil.success("Adding locale #{param.upcase}... ")
        result = with_connection { |backend| backend.add_locale(param) }
        puts(result.success ? 'Done.' : result.output.last)
        result.success
      end

    end

  end

end
