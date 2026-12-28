# frozen_string_literal: true

require 'spec_helper'
require 'support/api_v2_project'

# What the commands must not do to a project through API v2, and what they must still do.
describe 'WebTranslateIt::Commands with API v2, safety' do # rubocop:disable RSpec/DescribeClass
  include_context 'with an API v2 project'

  let(:target_locales) { %w[en fr de] }
  let(:real_configuration) do
    File.write('.wti', "api_key: #{api_token}\nproject_id: 12\n")
    WebTranslateIt::Configuration.new(Dir.pwd)
  end

  before { allow(WebTranslateIt::Prompt).to receive(:ask_yes_no).and_return(true) }

  after { WebTranslateIt::Connection.project_id = nil } # a configuration file sets it for the whole process

  def stub_source_lookup(path, id)
    stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => path}).to_return(json_response(200, list_body([source_file_body(id, path)])))
  end

  def stub_no_source_at(path)
    stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => path}).to_return(json_response(200, list_body([])))
  end

  def whole_manifest(*entries)
    stub_request(:get, "#{api_base}/projects/12/file_manifest").with(query: hash_including('limit' => '1000')).to_return(json_response(200, manifest_body(entries)))
  end

  def english(path = 'config/en.yml')
    manifest_entry(path, locale: 'en', source: true, checksum: 'cc')
  end

  describe 'rm on the path of a translation' do
    before do
      stub_no_source_at('config/fr.yml')
      whole_manifest(english, manifest_entry('config/fr.yml', checksum: 'aa'))
      write_local('config/en.yml', 'en: 1')
      write_local('config/fr.yml', 'fr: 1')
    end

    it 'says it is a translation, deletes nothing, and fails', :aggregate_failures do
      expect { expect(run(WebTranslateIt::Commands::Rm, ['config/fr.yml'])).to be false }
        .to output(%r{config/fr\.yml is a translation of config/en\.yml; run the command on the source file}).to_stdout
      expect(a_request(:delete, //)).not_to have_been_made
    end

    it 'keeps the local files' do
      expect { run(WebTranslateIt::Commands::Rm, ['config/fr.yml']) }.to output.to_stdout
      expect([File.exist?('config/en.yml'), File.exist?('config/fr.yml')]).to eq [true, true]
    end
  end

  describe 'mv on the path of a translation' do
    it 'says it is a translation, renames nothing, and fails', :aggregate_failures do
      stub_no_source_at('config/fr.yml')
      whole_manifest(english, manifest_entry('config/fr.yml', checksum: 'aa'))
      write_local('config/fr.yml', 'fr: 1')

      expect { expect(run(WebTranslateIt::Commands::Mv, ['config/fr.yml', 'app/fr.yml'])).to be false }
        .to output(%r{config/fr\.yml is a translation of config/en\.yml}).to_stdout
      expect(a_request(:patch, //)).not_to have_been_made
    end
  end

  describe 'rm on a source file' do
    it 'removes the local translations as well, which it read before the file left the project', :aggregate_failures do
      stub_source_lookup('config/en.yml', 1)
      whole_manifest(english, manifest_entry('config/fr.yml', checksum: 'aa'), manifest_entry('config/de.yml', locale: 'de', checksum: 'bb'))
      stub_request(:delete, "#{api_base}/projects/12/files/1").to_return(status: 204)
      %w[en fr de].each { |code| write_local("config/#{code}.yml", "#{code}: 1") }
      configuration = real_configuration

      expect { expect(WebTranslateIt::Commands::Rm.new(configuration, options, ['config/en.yml']).call).to be true }.to output.to_stdout
      expect(Dir.glob('config/*.yml')).to be_empty
    end
  end

  describe 'mv on a source file' do
    it 'renames the local source, drops the old translations and downloads them under their new path', :aggregate_failures do
      stub_source_lookup('config/en.yml', 1)
      stub_request(:get, "#{api_base}/projects/12/file_manifest").with(query: hash_including('limit' => '1000'))
                                                                 .to_return(json_response(200, manifest_body([english, manifest_entry('config/fr.yml', checksum: 'aa')])),
                                                                            json_response(200, manifest_body([english('app/en.yml'), manifest_entry('app/fr.yml', checksum: 'aa')])))
      stub_request(:patch, "#{api_base}/projects/12/files/1").to_return(json_response(200, source_file_body(1, 'app/en.yml')))
      stub_request(:get, content_url(1, 'fr')).to_return(status: 200, body: 'fr: new')
      write_local('config/en.yml', 'en: 1')
      write_local('config/fr.yml', 'fr: 1')
      FileUtils.mkpath('app')
      configuration = real_configuration

      expect { expect(WebTranslateIt::Commands::Mv.new(configuration, options, ['config/en.yml', 'app/en.yml']).call).to be true }.to output.to_stdout
      expect([File.exist?('app/en.yml'), File.exist?('config/en.yml'), File.exist?('config/fr.yml'), File.read('app/fr.yml')]).to eq [true, false, false, 'fr: new']
    end
  end

  describe 'pull with locales the project does not have' do
    it 'asks the manifest of the locales it has only', :aggregate_failures do
      options[:locale] = 'fr xx'
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), locale: 'fr')
      stub_request(:get, content_url).to_return(status: 200, body: 'fr: 1')

      expect { expect(run(WebTranslateIt::Commands::Pull)).to be true }.to output(/Locale xx doesn't exist/).to_stdout
      expect(a_request(:get, /locale=xx/)).not_to have_been_made
    end
  end

  describe 'plain pull' do
    it 'pulls the source files too, as with API v1, and does not warn about -l with the source locale', :aggregate_failures do
      stub_manifest(manifest_entry('config/en.yml', locale: 'en', source: true, checksum: 'cc'), locale: 'en')
      stub_manifest(locale: 'fr')
      stub_manifest(locale: 'de')
      stub = stub_request(:get, content_url(1, 'en')).to_return(status: 200, body: 'en: 1')
      expect { run(WebTranslateIt::Commands::Pull) }.to output.to_stdout
      expect(stub).to have_been_requested
      options[:locale] = 'en'
      expect { run(WebTranslateIt::Commands::Pull) }.not_to output(/doesn't exist/).to_stdout
    end
  end

  describe 'a pull which meets a rejected token in its threads' do
    it 'raises one error, and prints no backtrace', :aggregate_failures do
      files = %w[a b].each_with_index.map { |name, index| manifest_entry("config/#{name}.yml", file_id: index + 1, checksum: 'aa') }
      stub_manifest(*files, locale: 'fr')
      stub_manifest(locale: 'de')
      stub_manifest(locale: 'en')
      stub_request(:get, %r{/content}).to_return(error_response(401, 'invalid_token'))

      expect { expect { run(WebTranslateIt::Commands::Pull) }.to raise_error(WebTranslateIt::Backend::Error, /revoked or has expired/) }.not_to output.to_stderr
    end
  end

  describe 'diff of a file the project cannot give' do
    it 'says why' do
      stub_no_source_at('config/fr.yml')
      whole_manifest(manifest_entry('config/fr.yml', checksum: 'aa'))
      stub_request(:get, content_url).to_return(error_response(404, 'not_found', message: 'File not found'))
      write_local('config/fr.yml', 'fr: 1')

      expect { run(WebTranslateIt::Commands::Diff, ['config/fr.yml']) }.to output(%r{Couldn't fetch remote file config/fr\.yml: File not found}).to_stdout
    end
  end

  describe 'AutoFetch' do
    before do
      File.write('.wti', "api_key: #{api_token}\nproject_id: 12\n")
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), locale: 'fr')
      stub_request(:get, content_url).to_return(status: 200, body: 'fr: 1')
    end

    after { WebTranslateIt::Backend::V2::INFO_CACHE.clear }

    it 'never raises for a locale the project does not have' do
      allow(I18n).to receive(:locale).and_return('xx')

      expect { WebTranslateIt.fetch_translations }.not_to raise_error
    end

    it 'reads the project once for several requests' do
      allow(I18n).to receive(:locale).and_return('fr')
      2.times { WebTranslateIt.fetch_translations }

      expect(a_request(:get, "#{api_base}/projects/12")).to have_been_made.once
    end
  end
end
