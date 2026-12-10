# frozen_string_literal: true

require 'spec_helper'
require 'web_translate_it/backend/v2'
require 'support/api_v2'
require 'tmpdir'

describe WebTranslateIt::Configuration do
  include ApiV2Helpers

  let(:dir) { Dir.mktmpdir }
  let(:config_lines) { "api_key: #{api_token}" }

  def configuration
    described_class.new(dir)
  end

  around do |example|
    saved = %w[WTI_API_VERSION WTI_PROJECT_ID WTI_PROJECT_API_KEY].to_h { |name| [name, ENV.delete(name)] }
    example.run
  ensure
    FileUtils.remove_entry(dir)
    WebTranslateIt::Connection.project_id = nil
    saved.each { |name, value| value ? ENV[name] = value : ENV.delete(name) }
  end

  before do
    File.write(File.join(dir, '.wti'), config_lines)
    stub_project_token
    stub_project
  end

  describe 'with an API token' do
    it 'uses API v2' do
      expect(configuration.backend).to be_a(WebTranslateIt::Backend::V2)
    end

    it 'asks the token, then the project, then the locales' do
      config = configuration

      expect([config.project_name, config.source_locale, config.target_locales]).to eq ['Frontend', 'en', %w[en fr de]]
      expect(a_request(:get, "#{api_base}/token")).to have_been_made.once
    end

    it 'does not read the manifest to load the configuration' do
      configuration

      expect(a_request(:get, /file_manifest/)).not_to have_been_made
    end

    it 'reads the manifest of a locale only when asked for it, and only once' do
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), locale: 'fr')
      config = configuration

      expect(config.files_for(locale: 'fr').map(&:file_path)).to eq ['config/fr.yml']
      config.files_for(locale: 'fr')
      expect(a_request(:get, /file_manifest/)).to have_been_made.once
    end

    it 'reads each locale on its own' do
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), locale: 'fr')
      stub_manifest(manifest_entry('config/de.yml', locale: 'de', checksum: 'bb', file_id: 2), locale: 'de')
      config = configuration
      config.files_for(locale: 'fr')

      expect(config.files_for(locale: 'de').map(&:file_path)).to eq ['config/de.yml']
    end

    it 'reads the whole manifest for all files, and then for no locale again', :aggregate_failures do
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), manifest_entry('config/en.yml', locale: 'en', source: true, checksum: 'cc'))
      config = configuration

      expect(config.files.size).to eq 2
      expect(config.files_for(locale: 'fr').size).to eq 1
      expect(a_request(:get, /file_manifest/)).to have_been_made.once
    end

    it 'finds the translations of a source file' do
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), manifest_entry('config/en.yml', locale: 'en', source: true, checksum: 'cc'))
      config = configuration
      master = config.files_for(locale: 'en').first

      expect(config.target_files_for(master).map(&:file_path)).to eq ['config/fr.yml']
    end

    it 'looks files up by path through the API, not through the manifest' do
      stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'}).to_return(json_response(200, list_body([source_file_body(1, 'config/en.yml')])))

      expect(configuration.files_for(paths: ['config/en.yml']).map(&:id)).to eq [1]
      expect(a_request(:get, /file_manifest/)).not_to have_been_made
    end

    it 'looks a path up once, however often it is asked for' do
      lookup = stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'}).to_return(json_response(200, list_body([source_file_body(1, 'config/en.yml')])))
      config = configuration
      3.times { config.files_for(paths: ['config/en.yml']) }

      expect(lookup).to have_been_requested.once
    end

    it 'scans the manifest once for a path which is not there, however often it is asked for', :aggregate_failures do
      stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'nope.yml'}).to_return(json_response(200, list_body([])))
      stub_manifest
      config = configuration
      2.times { expect(config.files_for(paths: ['nope.yml'])).to eq [] }

      expect(a_request(:get, /file_manifest/)).to have_been_made.once
    end

    it 'looks the paths up again after a reload' do
      lookup = stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'}).to_return(json_response(200, list_body([source_file_body(1, 'config/en.yml')])))
      config = configuration
      config.files_for(paths: ['config/en.yml'])
      config.reload
      config.files_for(paths: ['config/en.yml'])

      expect(lookup).to have_been_requested.twice
    end

    it 'leaves out the files the configuration ignores' do
      File.write(File.join(dir, '.wti'), "#{config_lines}\nignore_files: ['*.po']\n")
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), manifest_entry('config/fr.po', checksum: 'bb', file_id: 2))

      expect { expect(configuration.files_for(locale: 'fr').map(&:file_path)).to eq ['config/fr.yml'] }.to output(%r{Ignoring config/fr\.po}).to_stdout
    end

    it 'reads the manifest again after a reload' do
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), locale: 'fr')
      config = configuration
      config.files_for(locale: 'fr')
      config.reload
      config.files_for(locale: 'fr')

      expect(a_request(:get, /file_manifest/)).to have_been_made.twice
    end
  end

  describe 'with a project id' do
    let(:config_lines) { "api_key: #{api_token}\nproject_id: 12" }

    it 'does not ask the token' do
      configuration

      expect(a_request(:get, "#{api_base}/token")).not_to have_been_made
    end

    it 'takes WTI_PROJECT_ID over the configuration file' do
      ENV['WTI_PROJECT_ID'] = '12'
      File.write(File.join(dir, '.wti'), "api_key: #{api_token}\nproject_id: 99")

      expect(configuration.backend.project_id).to eq 12
    end
  end

  describe 'with an organization token' do
    it 'stops, and lists the projects to choose from' do
      stub_request(:get, "#{api_base}/token").to_return(json_response(200, token_body(owner_type: 'organization')))
      stub_request(:get, "#{api_base}/projects").to_return(json_response(200, list_body([project_body(id: 12), project_body(id: 14, name: 'Mobile')])))

      expect { configuration }.to raise_error(WebTranslateIt::Backend::Error, /organization token.*12  Frontend.*14  Mobile/m)
    end
  end

  describe 'with a project which only accepts legacy API keys' do
    it 'says so, and does not use API v1' do
      stub_request(:get, "#{api_base}/projects/12").to_return(error_response(403, 'api_tokens_not_enabled'))

      expect { configuration }.to raise_error(WebTranslateIt::Backend::Error, /doesn't accept API tokens yet/)
      expect(a_request(:get, %r{/api/projects/})).not_to have_been_made
    end
  end

  describe 'with API v1 forced' do
    let(:v1_project) do
      {'project' => {'name' => 'Legacy', 'source_locale' => {'code' => 'en'}, 'target_locales' => [{'code' => 'fr'}],
                     'project_files' => [{'id' => 1, 'name' => 'config/fr.yml', 'locale_code' => 'fr', 'hash_file' => 'aa', 'fresh' => true}]}}
    end

    before { stub_request(:get, 'https://webtranslateit.com/api/projects/current').to_return(status: 200, body: v1_project.to_json) }

    it 'goes to API v1 with WTI_API_VERSION=1, even for an API token' do
      ENV['WTI_API_VERSION'] = '1'

      expect(configuration.files_for(locale: 'fr').map(&:file_path)).to eq ['config/fr.yml']
    end

    it 'goes to API v1 with api_version: 1 in the configuration file' do
      File.write(File.join(dir, '.wti'), "#{config_lines}\napi_version: 1")

      expect(configuration.backend).to be_a(WebTranslateIt::Backend::V1)
    end

    it 'lets WTI_API_VERSION win over the configuration file' do
      File.write(File.join(dir, '.wti'), "#{config_lines}\napi_version: 1")
      ENV['WTI_API_VERSION'] = '2'

      expect(configuration.backend).to be_a(WebTranslateIt::Backend::V2)
    end
  end

  describe 'with a legacy key and API v2 forced' do
    it 'stops, saying API v2 needs an API token' do
      File.write(File.join(dir, '.wti'), "api_key: proj_pvt_key\napi_version: 2")

      expect { configuration }.to raise_error(WebTranslateIt::Backend::Error, /API v2 needs an API token \(wti_…\)/)
    end
  end
end
