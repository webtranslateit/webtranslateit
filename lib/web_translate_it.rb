# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'yaml'
require 'erb'
require 'net/http'
require 'net/https'
require 'openssl'
require 'uri'
require 'digest/md5'
require 'digest/sha1'
require 'English'
require 'tempfile'
require 'zip'

require 'web_translate_it/connection'
require 'web_translate_it/util'
require 'web_translate_it/util/string_util'
require 'web_translate_it/util/hash_util'
require 'web_translate_it/util/spinner'
require 'web_translate_it/util/http_response'
require 'web_translate_it/util/concurrency'
require 'web_translate_it/util/prompt'
require 'web_translate_it/util/project_id_text'
require 'web_translate_it/backend'
require 'web_translate_it/configuration'
require 'web_translate_it/translation_file'
require 'web_translate_it/api_resource'
require 'web_translate_it/string'
require 'web_translate_it/translation_base'
require 'web_translate_it/translation'
require 'web_translate_it/term'
require 'web_translate_it/term_translation'
require 'web_translate_it/auto_fetch'
require 'web_translate_it/commands/base'
require 'web_translate_it/commands/pull'
require 'web_translate_it/commands/push'
require 'web_translate_it/commands/diff'
require 'web_translate_it/commands/add'
require 'web_translate_it/commands/rm'
require 'web_translate_it/commands/mv'
require 'web_translate_it/commands/addlocale'
require 'web_translate_it/commands/rmlocale'
require 'web_translate_it/commands/init'
require 'web_translate_it/commands/match'
require 'web_translate_it/commands/status'
require 'web_translate_it/runner'
require 'web_translate_it/project'

module WebTranslateIt

  def self.fetch_translations
    config = Configuration.new(Dir.pwd, '.wti', project_cache_ttl: 300)
    locale = I18n.locale.to_s
    return if config.ignore_locales.include?(locale)

    config.logger&.debug { "   Fetching #{locale} language file(s) from WebTranslateIt" }
    config.backend.session do |backend|
      config.files_for(locale: locale).each { |file| file.fetch(backend) }
    end
  end

end
