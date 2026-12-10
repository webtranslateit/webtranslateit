# frozen_string_literal: true

require 'webtranslateit/sdk'

module WebTranslateIt

  module Backend

    # Turns what the SDK raises into the one-line messages `wti` prints. The texts of the
    # errors v1 already had (a revoked token, a read-only token) are reused.
    module V2Errors

      LEGACY_ONLY = "This project doesn't accept API tokens yet. A manager can enable them in Project settings → API, or use the project's legacy API key."
      LEGACY_KEY = 'API v2 needs an API token (wti_…), not a legacy API key. Create one in Project settings → API (or Account settings → API tokens).'

      CONFLICTS = {
        'duplicate_file' => 'A file with this path already exists in the project.',
        'file_not_ready' => 'The file is still being imported on WebTranslateIt. Try again in a moment.'
      }.freeze

      # Errors which would repeat for every file: the credential or the account is at fault.
      FATAL = [SDK::AuthenticationError, SDK::PermissionDeniedError, SDK::PaymentRequiredError].freeze

      # Whether the whole command should stop rather than report this file and carry on.
      def self.fatal?(error)
        FATAL.any? { |klass| error.is_a?(klass) }
      end

      # One line. The request id is added for server errors, and whenever `debug` is on.
      def self.message(error, debug: false)
        text = describe(error)
        request_id = error.request_id if error.respond_to?(:request_id)
        return text unless request_id && (debug || server_error?(error))

        "#{text} (request id #{request_id})"
      end

      def self.server_error?(error)
        error.is_a?(SDK::ServerError)
      end

      def self.describe(error) # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
        case error
        when SDK::AuthenticationError then authentication(error)
        when SDK::PermissionDeniedError then permission(error)
        when SDK::PaymentRequiredError then "Payment required: #{error.message}"
        when SDK::ConflictError then CONFLICTS.fetch(error.code) { error.message }
        when SDK::ServerError then server_error(error)
        when SDK::InvalidRequestError then invalid_request(error)
        when SDK::PayloadTooLargeError then "File too large: #{error.message}"
        when SDK::RateLimitError then rate_limit(error)
        when SDK::ConnectionError then "Couldn't reach webtranslateit.com: #{error.message}"
        when SDK::ResponseParseError then "Unexpected answer from the API: #{error.message}"
        else error.message
        end
      end

      def self.authentication(error)
        return LEGACY_KEY if error.code == 'legacy_key_not_accepted'

        HttpResponse::FRIENDLY_MESSAGES.fetch('invalid_token')
      end

      def self.permission(error)
        case error.code
        when 'api_tokens_not_enabled' then LEGACY_ONLY
        when 'insufficient_scope' then HttpResponse::FRIENDLY_MESSAGES.fetch('insufficient_scope')
        else "Not allowed: #{error.message}"
        end
      end

      def self.invalid_request(error)
        field = error.details.first&.field
        field ? "#{error.message} (#{field})" : error.message
      end

      # `service_unavailable` carries advice ("ask for less"), which is worth more than ours.
      def self.server_error(error)
        return error.message if error.code == 'service_unavailable'

        "Server temporarily unavailable (HTTP #{error.status}). Try again later."
      end

      def self.rate_limit(error)
        wait = error.retry_after
        wait ? "Rate limited. Try again in #{wait.ceil} seconds." : 'Rate limited. Try again in a moment.'
      end

      private_class_method :server_error, :describe, :authentication, :permission, :invalid_request, :rate_limit, :server_error?

    end

  end

end
