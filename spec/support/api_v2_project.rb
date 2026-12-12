# frozen_string_literal: true

require 'tmpdir'
require 'web_translate_it/backend/v2'
require 'support/api_v2'

# A configuration of project 12 reached through API v2, run in a temporary directory.
RSpec.shared_context 'with an API v2 project' do
  include ApiV2Helpers

  let(:backend) { build_v2 }
  let(:target_locales) { %w[fr de] }
  let(:options) do
    hash = {force: false, threads: 2, locale: nil, all: false, wait: true}
    def hash.method_missing(name, *_args) = self[name]
    def hash.respond_to_missing?(_name, _include_private = false) = true
    hash
  end
  let(:configuration) do
    config = WebTranslateIt::Configuration.allocate
    config.api_key = api_token
    config.instance_variable_set(:@backend, backend)
    config.source_locale = 'en'
    config.target_locales = target_locales
    config.ignore_locales = []
    config.needed_locales = []
    config.files = []
    config.instance_variable_set(:@lazy_manifest, true)
    config.instance_variable_set(:@loaded_locales, [])
    config
  end

  def run(klass, parameters = [])
    klass.new(configuration, options, parameters).call
  end

  around do |example|
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  end

  before { stub_project }
end
