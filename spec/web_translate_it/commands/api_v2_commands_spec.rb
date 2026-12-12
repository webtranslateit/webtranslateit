# frozen_string_literal: true

require 'spec_helper'
require 'web_translate_it/backend/v2'
require 'support/api_v2_project'
require 'tmpdir'

# The commands through API v2: same loops and output as with API v1, other requests.
describe 'WebTranslateIt::Commands with API v2' do # rubocop:disable RSpec/DescribeClass
  include_context 'with an API v2 project'

  describe 'pull' do
    it 'reads one manifest per locale, downloads what changed and skips the rest', :aggregate_failures do
      write_local('config/de.yml', 'de: 1')
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), locale: 'fr')
      stub_manifest(manifest_entry('config/de.yml', locale: 'de', file_id: 2, checksum: Digest::MD5.hexdigest('de: 1')), locale: 'de')
      stub_request(:get, content_url).to_return(status: 200, body: 'fr: 1')

      expect { expect(run(WebTranslateIt::Commands::Pull)).to be true }.to output(/Skipped.*\n.*OK|OK.*\n.*Skipped/).to_stdout
      expect(File.read('config/fr.yml')).to eq 'fr: 1'
    end

    it 'fails when a file cannot be downloaded' do
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), locale: 'fr')
      stub_manifest(locale: 'de')
      stub_request(:get, content_url).to_return(error_response(404, 'not_found', message: 'File not found'))

      expect { expect(run(WebTranslateIt::Commands::Pull)).to be false }.to output(/File not found/).to_stdout
    end

    describe 'with --zip' do
      let(:archives_url) { "#{api_base}/projects/12/archives" }
      let(:zip) { zip_of('config/fr.yml' => 'fr: 1', 'config/de.yml' => 'de: 1') }

      before do
        options[:zip] = true
        stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), locale: 'fr')
        stub_manifest(manifest_entry('config/de.yml', locale: 'de', file_id: 2, checksum: 'bb'), locale: 'de')
        stub_request(:get, "#{archives_url}/5/content").to_return(status: 200, body: zip)
      end

      def pull(result)
        expect { expect(run(WebTranslateIt::Commands::Pull)).to be result }
      end

      it 'takes every locale from one archive, and waits for it', :aggregate_failures do
        create = stub_request(:post, archives_url).with(body: {locales: %w[de fr]}).to_return(json_response(202, archive_body(status: 'queued')))
        stub_request(:get, "#{archives_url}/5").to_return(json_response(200, archive_body(zip)))

        pull(true).to output(/building an archive.*using 1 archive request/m).to_stdout
        expect([File.read('config/fr.yml'), File.read('config/de.yml')]).to eq ['fr: 1', 'de: 1']
        expect(create).to have_been_requested.once
        expect(a_request(:get, /locales.*content/)).not_to have_been_made
      end

      it 'downloads the files which are not in the archive one by one', :aggregate_failures do
        partial = zip_of('config/de.yml' => 'de: 1')
        stub_request(:post, archives_url).to_return(json_response(200, archive_body(partial)))
        stub_request(:get, "#{archives_url}/5/content").to_return(status: 200, body: partial)
        stub_request(:get, content_url).to_return(status: 200, body: 'fr: alone')

        pull(true).to output(/1 file\(s\) not in the archive/).to_stdout
        expect(File.read('config/fr.yml')).to eq 'fr: alone'
      end

      it 'downloads every file one by one when there is no archive to be had', :aggregate_failures do
        stub_request(:post, archives_url).to_return(json_response(202, archive_body(status: 'failed', error: {code: 'timed_out', message: 'Interrupted.'})))
        stub_request(:get, content_url).to_return(status: 200, body: 'fr: 1')
        stub_request(:get, content_url(2, 'de')).to_return(status: 200, body: 'de: 1')

        pull(true).to output(/Couldn't get an archive of the files: Interrupted/).to_stdout
        expect([File.read('config/fr.yml'), File.read('config/de.yml')]).to eq ['fr: 1', 'de: 1']
      end

      it 'stops at an error which would repeat for every file' do
        stub_request(:post, archives_url).to_return(error_response(402, 'organization_frozen', message: 'Frozen'))

        expect { run(WebTranslateIt::Commands::Pull) }.to raise_error(WebTranslateIt::Backend::Error, /Payment required/)
      end

      it 'asks for no archive when every file is up to date' do
        stub_manifest(manifest_entry('config/fr.yml', checksum: Digest::MD5.hexdigest('fr: 1')), locale: 'fr')
        stub_manifest(locale: 'de')
        write_local('config/fr.yml', 'fr: 1')

        pull(true).to output(/Skipped/).to_stdout
        expect(a_request(:post, archives_url)).not_to have_been_made
      end

      it 'fetches a file whose translations changed since its checksum' do
        stub_manifest(manifest_entry('config/fr.yml', checksum: Digest::MD5.hexdigest('fr: 0'), up_to_date: false), locale: 'fr')
        write_local('config/fr.yml', 'fr: 0')
        stub_request(:post, archives_url).to_return(json_response(200, archive_body(zip)))

        pull(true).to output.to_stdout
        expect(File.read('config/fr.yml')).to eq 'fr: 1'
      end
    end

    it 'downloads every file again with --force' do
      write_local('config/fr.yml', 'fr: 1')
      options[:force] = true
      stub_manifest(manifest_entry('config/fr.yml', checksum: Digest::MD5.hexdigest('fr: 1')), locale: 'fr')
      stub_manifest(locale: 'de')
      stub = stub_request(:get, content_url).to_return(status: 200, body: 'fr: 2')
      expect { run(WebTranslateIt::Commands::Pull) }.to output.to_stdout

      expect(stub).to have_been_requested
    end
  end

  describe 'push' do
    before do
      write_local('config/en.yml', "en: 1\n")
      stub_manifest(manifest_entry('config/en.yml', locale: 'en', source: true, checksum: 'old'), locale: 'en')
    end

    def stub_import(import)
      stub_request(:put, put_pattern).to_return(json_response(202, import_body(status: 'queued')))
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import))
    end

    def put_pattern
      /#{Regexp.escape(content_url(1, 'en'))}/
    end

    it 'waits for the import and reports the segments added and updated' do
      stub_import(import_body)

      expect { expect(run(WebTranslateIt::Commands::Push)).to be true }.to output(/OK \(3 segments added, 2 updated\)/).to_stdout
    end

    it 'prints each parse error with its line, and fails' do
      stub_import(import_body(status: 'failed', errors: [{code: 'parse_error', message: 'bad indentation', line: 4}]))

      expect { expect(run(WebTranslateIt::Commands::Push)).to be false }.to output(/Import failed.*\n\s+line 4: bad indentation/).to_stdout
    end

    it 'exits successfully on an import which is still running' do
      stub_import(import_body(status: 'processing'))

      expect { expect(run(WebTranslateIt::Commands::Push)).to be true }.to output(/outcome unknown \(import 7 still running\)/).to_stdout
    end

    it 'does not wait with --no-wait' do
      options[:wait] = false
      stub_request(:put, put_pattern).to_return(json_response(202, import_body(status: 'queued')))

      expect { run(WebTranslateIt::Commands::Push) }.to output(/Accepted \(import 7\)/).to_stdout
      expect(a_request(:get, %r{/imports/})).not_to have_been_made
    end

    it 'pushes the target files together and waits for their imports at once' do
      options[:locale] = 'fr de'
      %w[fr de].each_with_index do |code, index|
        write_local("config/#{code}.yml", "#{code}: 1")
        stub_manifest(manifest_entry("config/#{code}.yml", locale: code, file_id: index + 5, checksum: 'old'), locale: code)
        stub_request(:put, /#{Regexp.escape(content_url(index + 5, code))}/).to_return(json_response(202, import_body(id: 20 + index, status: 'queued')))
        stub_request(:get, "#{api_base}/projects/12/imports/#{20 + index}").to_return(json_response(200, import_body(id: 20 + index)))
      end

      expect { expect(run(WebTranslateIt::Commands::Push)).to be true }.to output(/translations saved.*\n.*translations saved/).to_stdout
    end

    it 'looks a path up through the API' do
      stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'}).to_return(json_response(200, list_body([source_file_body(1, 'config/en.yml')])))
      stub_project
      stub_import(import_body)

      expect { expect(run(WebTranslateIt::Commands::Push, ['config/en.yml'])).to be true }.to output(/OK/).to_stdout
    end
  end

  describe 'status' do
    def stub_stats(*entries)
      stub_request(:get, "#{api_base}/projects/12/stats").to_return(json_response(200, {file_id: nil, data: entries}))
    end

    def exit_status
      run(WebTranslateIt::Commands::Status)
    rescue SystemExit => e
      e.status
    end

    it 'exits 0 when everything is translated and proofread' do
      stub_stats(stats_entry('fr'))

      expect { expect(run(WebTranslateIt::Commands::Status)).to be true }.to output(/fr: 100% translated, 100% completed/).to_stdout
    end

    it 'exits 100 when segments are untranslated' do
      stub_stats(stats_entry('fr', untranslated: 4, proofread: 6))

      expect { expect(exit_status).to eq 100 }.to output(/fr: 60% translated, 60% completed/).to_stdout
    end

    it 'exits 101 when everything is translated but not proofread' do
      stub_stats(stats_entry('fr', unproofread: 4, proofread: 6))

      expect { expect(exit_status).to eq 101 }.to output(/fr: 100% translated, 60% completed/).to_stdout
    end

    it 'counts one file when given its path' do
      stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'}).to_return(json_response(200, list_body([source_file_body(5, 'config/en.yml')])))
      stub_project
      stub = stub_request(:get, "#{api_base}/projects/12/stats").with(query: {'file_id' => '5'}).to_return(json_response(200, {file_id: 5, data: [stats_entry('fr')]}))

      expect { run(WebTranslateIt::Commands::Status, ['config/en.yml']) }.to output(%r{Statistics for 'config/en.yml'}).to_stdout
      expect(stub).to have_been_requested
    end

    it 'stops with the advice of the server when the counts take too long' do
      stub_request(:get, "#{api_base}/projects/12/stats").to_return(error_response(503, 'service_unavailable', message: 'This took too long. Ask for less, for example for one file only.'))

      expect { run(WebTranslateIt::Commands::Status) }.to raise_error(WebTranslateIt::Backend::Error, /Ask for less/)
    end
  end

  describe 'add, rm, mv and locales' do
    it 'adds a file under its plain path, spaces included' do
      write_local('config/my file.yml', "en: 1\n")
      stub_manifest(locale: 'en')
      stub_request(:post, "#{api_base}/projects/12/files").with(query: {'path' => 'config/my file.yml'})
                                                          .to_return(json_response(201, {file: source_file_body(9, 'config/my file.yml'), file_import: import_body(status: 'queued')}))
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body))

      expect { expect(run(WebTranslateIt::Commands::Add, ['config/my file.yml'])).to be true }.to output(/Created \(3 segments\)/).to_stdout
    end

    it 'removes a file, and its local copies, once confirmed', :aggregate_failures do
      write_local('config/en.yml', 'en: 1')
      stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'}).to_return(json_response(200, list_body([source_file_body(3, 'config/en.yml')])))
      stub_project
      stub_manifest(manifest_entry('config/en.yml', locale: 'en', source: true, file_id: 3))
      stub_request(:delete, "#{api_base}/projects/12/files/3").to_return(status: 204)
      allow(WebTranslateIt::Prompt).to receive(:ask_yes_no).and_return(true)

      expect { expect(run(WebTranslateIt::Commands::Rm, ['config/en.yml'])).to be true }.to output(%r{Deleted config/en.yml}).to_stdout
      expect(File).not_to exist('config/en.yml')
    end

    it 'renames a file remotely before moving it locally, and does not move it when refused', :aggregate_failures do
      write_local('config/en.yml', 'en: 1')
      stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'}).to_return(json_response(200, list_body([source_file_body(3, 'config/en.yml')])))
      stub_project
      stub_request(:patch, "#{api_base}/projects/12/files/3").to_return(error_response(409, 'duplicate_file'))
      stub_manifest(manifest_entry('config/en.yml', locale: 'en', source: true, file_id: 3))
      allow(WebTranslateIt::Prompt).to receive(:ask_yes_no).and_return(true)

      expect { expect(run(WebTranslateIt::Commands::Mv, ['config/en.yml', 'app/en.yml'])).to be false }.to output(/already exists/).to_stdout
      expect(File).to exist('config/en.yml')
    end

    it 'adds locales, and fails on one the project has' do
      stub_request(:post, "#{api_base}/projects/12/locales").to_return(json_response(201, locale_body('it')), error_response(409, 'conflict', message: 'Locale fr already exists'))

      expect { expect(run(WebTranslateIt::Commands::Addlocale, %w[it fr])).to be false }.to output(/Done\.\n.*Locale fr already exists/).to_stdout
    end

    it 'removes a locale once confirmed', :aggregate_failures do
      stub = stub_request(:delete, "#{api_base}/projects/12/locales/fr").to_return(status: 204)
      allow(WebTranslateIt::Prompt).to receive(:ask_yes_no).and_return(true)

      expect { expect(run(WebTranslateIt::Commands::Rmlocale, %w[fr])).to be true }.to output(/Done\./).to_stdout
      expect(stub).to have_been_requested
    end
  end

  describe 'init' do
    let(:command) { WebTranslateIt::Commands::Init.new(nil, {}, [api_token]) }

    around do |example|
      saved = %w[WTI_PROJECT_API_KEY WTI_PROJECT_ID].to_h { |name| [name, ENV.delete(name)] }
      example.run
    ensure
      WebTranslateIt::Connection.hint_without_config_file = nil
      saved.each { |name, value| value ? ENV[name] = value : ENV.delete(name) }
    end

    it 'writes the project id the token belongs to' do
      stub_project_token
      stub_project
      expect { command.call }.to output(/Frontend was successfully initialized/).to_stdout

      expect(YAML.safe_load_file('.wti')).to include('api_key' => api_token, 'project_id' => 12)
    end

    it 'does not hint at missing locales when the project has a target locale' do
      stub_project_token
      stub_project
      expect { command.call }.not_to output(/target locale setup/).to_stdout
    end
  end
end
