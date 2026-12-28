# frozen_string_literal: true

require 'spec_helper'
require 'web_translate_it/backend/v2'
require 'support/api_v2'
require 'tmpdir'

# Review of the API v2 backend: what went wrong at the edges.
describe WebTranslateIt::Backend::V2 do
  include ApiV2Helpers

  subject(:backend) { build_v2 }

  def build_file(path, locale: 'fr', checksum: nil, fresh: true, id: 1, master_id: 1)
    WebTranslateIt::TranslationFile.new(id, path, locale, api_token, remote_checksum: checksum, fresh: fresh, master_id: master_id, digest: backend.digest)
  end

  around do |example|
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  end

  describe 'a locale the project does not have' do
    it 'has no files, and costs no manifest request', :aggregate_failures do
      stub_project

      expect(backend.files(locale: 'xx')).to eq []
      expect(a_request(:get, /file_manifest/)).not_to have_been_made
    end

    it 'has files for the source locale' do
      stub_project
      stub_manifest(manifest_entry('config/en.yml', locale: 'en', source: true), locale: 'en')

      expect(backend.files(locale: 'en').map(&:file_path)).to eq ['config/en.yml']
    end
  end

  describe 'the project' do
    it 'is read once, whatever is asked after it', :aggregate_failures do
      stub_project
      stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'}).to_return(json_response(200, list_body([source_file_body(1, 'config/en.yml')])))
      backend.project_info
      backend.files(paths: ['config/en.yml'])

      expect(a_request(:get, "#{api_base}/projects/12")).to have_been_made.once
    end

    it 'is kept between backends for the time asked', :aggregate_failures do
      stub_project
      described_class.new(api_token, project_id: 12, info_ttl: 60).project_info
      described_class.new(api_token, project_id: 12, info_ttl: 60).project_info

      expect(a_request(:get, "#{api_base}/projects/12")).to have_been_made.once
    ensure
      WebTranslateIt::Backend::V2::INFO_CACHE.clear
    end

    it 'is read again without a time to keep it' do
      stub_project
      2.times { described_class.new(api_token, project_id: 12).project_info }

      expect(a_request(:get, "#{api_base}/projects/12")).to have_been_made.twice
    end

    it 'lists the source locale among its target locales, as API v1 did' do
      stub_project

      expect(backend.project_info['target_locales'].map { |locale| locale['code'] }).to eq %w[en fr de]
    end
  end

  describe '#upload when another import blocks it' do
    let(:file) { build_file('config/en.yml', locale: 'en', master_id: nil, checksum: 'old') }

    before { write_local('config/en.yml', 'en: 1') }

    it 'says it was not pushed, and fails', :aggregate_failures do
      busy = error_response(409, 'import_in_progress', details: [{code: 'import_in_progress', message: 'busy', import_id: 5}])
      stub_request(:put, /#{Regexp.escape(content_url(1, 'en'))}/).to_return(busy)
      stub_request(:get, "#{api_base}/projects/12/imports/5").to_return(json_response(200, import_body(id: 5, status: 'processing')))
      result = backend.upload(file)

      expect(result.success).to be false
      expect(result.output.last).to include 'not pushed: another import is still running, try again'
    end

    it 'still calls an import of its own which does not end in time of unknown outcome' do
      stub_request(:put, /#{Regexp.escape(content_url(1, 'en'))}/).to_return(json_response(202, import_body(status: 'queued')))
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body(status: 'processing')))

      expect(backend.upload(file).output.last).to include 'outcome unknown (import 7 still running)'
    end
  end

  describe 'the time to wait for many imports' do
    {1 => 300, 299 => 300, 900 => 900, 5000 => 1800}.each do |count, seconds|
      it "is #{seconds} seconds for #{count} imports" do
        expect(backend.send(:batch_timeout, count)).to eq seconds
      end
    end

    it 'is given to the SDK' do
      files = [build_file('a/fr.yml', id: 1, checksum: 'x'), build_file('b/fr.yml', id: 2, checksum: 'x')]
      files.each do |file|
        write_local(file.file_path, file.id.to_s)
        stub_request(:put, /#{Regexp.escape(content_url(file.id))}/).to_return(json_response(202, import_body(id: 6 + file.id, status: 'queued')))
      end
      allow(backend.client).to receive(:wait_for_imports).and_return([])
      backend.upload_many(files) { nil }

      expect(backend.client).to have_received(:wait_for_imports).with(12, [7, 8], timeout: 300)
    end
  end

  describe 'local input and output errors' do
    it 'fail the file of a download which cannot be written, and the others carry on', :aggregate_failures do
      FileUtils.mkpath('config/fr.yml') # a directory where the file should go
      stub_request(:get, content_url).to_return(status: 200, body: 'fr: 1')
      result = backend.download(build_file('config/fr.yml', checksum: 'aa'))

      expect(result.success).to be false
      expect(result.output.last).to include 'An error occured'
    end

    it 'fail the file of an upload which cannot be read', :aggregate_failures do
      FileUtils.mkpath('config/en.yml')
      result = backend.upload(build_file('config/en.yml', locale: 'en', master_id: nil, checksum: 'aa'))

      expect(result.success).to be false
      expect(result.output.last).to include 'An error occured'
    end
  end

  describe 'a download' do
    it 'replaces the file through a temporary file in the same directory', :aggregate_failures do
      write_local('config/fr.yml', 'old')
      File.chmod(0o640, 'config/fr.yml')
      stub_request(:get, content_url).to_return(status: 200, body: 'fr: new')
      allow(File).to receive(:rename).and_call_original
      backend.download(build_file('config/fr.yml', checksum: 'aa'))

      expect(File).to have_received(:rename).with(%r{\Aconfig/\.wti-.*\.tmp\z}, 'config/fr.yml')
      expect([File.read('config/fr.yml'), format('%o', File.stat('config/fr.yml').mode & 0o777), Dir.children('config')]).to eq ['fr: new', '640', ['fr.yml']]
    end

    it 'never sends an empty If-None-Match' do
      write_local('config/fr.yml', 'old')
      file = build_file('config/fr.yml', checksum: 'aa', fresh: false)
      allow(file).to receive(:local_checksum).and_return('')
      stub = stub_request(:get, content_url).to_return(status: 200, body: 'new')
      backend.download(file)

      expect(a_request(:get, content_url).with { |request| request.headers.key?('If-None-Match') }).not_to have_been_made
      expect(stub).to have_been_requested
    end
  end

  describe 'waiting out a busy server' do
    let(:file) { build_file('config/fr.yml') }

    it 'says so for a 503 which asks for more than 2 seconds' do
      stub_request(:get, content_url).to_return(error_response(503, 'service_unavailable', headers: {'Retry-After' => '3'}), {status: 200, body: 'x'})

      expect { backend.download(file) }.to output(/\AServer unavailable \(HTTP 503\)\. Will retry in [34] seconds\.\n\z/).to_stdout
    end

    it 'says so for a file which is still being imported' do
      stub_request(:get, content_url).to_return(error_response(409, 'file_not_ready', headers: {'Retry-After' => '3'}), {status: 200, body: 'x'})

      expect { backend.download(file) }.to output(/The file is still being imported\. Will retry in 3 seconds\./).to_stdout
    end
  end

  describe '#remote_content' do
    it 'keeps the reason it found nothing' do
      stub_request(:get, content_url).to_return(error_response(404, 'not_found', message: 'File not found'))
      backend.remote_content(build_file('config/fr.yml'))

      expect(backend.last_error).to eq 'File not found'
    end
  end
end
