# frozen_string_literal: true

require 'spec_helper'
require 'web_translate_it/backend/v2'
require 'support/api_v2'
require 'tmpdir'

describe WebTranslateIt::Backend::V2 do
  include ApiV2Helpers

  subject(:backend) { build_v2 }

  def build_file(path, locale: 'fr', checksum: nil, fresh: true, id: 1, master_id: 1)
    WebTranslateIt::TranslationFile.new(id, path, locale, api_token, remote_checksum: checksum, fresh: fresh, master_id: master_id, digest: backend.digest)
  end

  # Uploads carry their options in the query.
  def put_url(file_id = 1, locale = 'fr')
    /\A#{Regexp.escape(content_url(file_id, locale))}(\?|\z)/
  end

  def md5(content)
    Digest::MD5.hexdigest(content)
  end

  around do |example|
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  end

  describe 'project resolution' do
    it 'uses the project id it was given, without asking the token' do
      stub_project
      backend.project_info

      expect(a_request(:get, "#{api_base}/token")).not_to have_been_made
    end

    it 'asks the token for the project it belongs to' do
      stub_project_token
      stub_project
      project_id = build_v2(project_id: nil).project_id

      expect(project_id).to eq 12
    end

    it 'lists the projects of an organization token and asks for a project id' do
      stub_request(:get, "#{api_base}/token").to_return(json_response(200, token_body(owner_type: 'organization', owner_id: 3)))
      stub_request(:get, "#{api_base}/projects").to_return(json_response(200, list_body([project_body(id: 12), project_body(id: 14, name: 'Mobile')])))

      expect { build_v2(project_id: nil).project_id }
        .to raise_error(WebTranslateIt::Backend::Error, /organization token.*`project_id` in \.wti.*12  Frontend\n.*14  Mobile/m)
    end

    it 'only mentions WTI_PROJECT_ID when there is no configuration file yet' do
      stub_request(:get, "#{api_base}/token").to_return(json_response(200, token_body(owner_type: 'organization')))
      stub_request(:get, "#{api_base}/projects").to_return(json_response(200, list_body([])))
      WebTranslateIt::Connection.hint_without_config_file = true

      expect { build_v2(project_id: nil).project_id }.to raise_error(WebTranslateIt::Backend::Error, /Set `WTI_PROJECT_ID` to/)
    ensure
      WebTranslateIt::Connection.hint_without_config_file = nil
    end
  end

  describe '#project_info' do
    it 'describes the project the way API v1 did' do
      stub_project

      expect(backend.project_info).to eq(
        'name' => 'Frontend', 'source_locale' => {'code' => 'en'}, 'target_locales' => [{'code' => 'en'}, {'code' => 'fr'}, {'code' => 'de'}], 'file_count' => 2
      )
    end

    it 'sends the token as a bearer and names wti in the user agent' do
      stub_project
      backend.project_info

      expect(a_request(:get, "#{api_base}/projects/12").with(headers: {'Authorization' => "Bearer #{api_token}", 'User-Agent' => %r{wti/4\.0\.0}}))
        .to have_been_made
    end

    it 'explains that a project which does not accept API tokens yet needs its legacy key' do
      stub_request(:get, "#{api_base}/projects/12").to_return(error_response(403, 'api_tokens_not_enabled'))

      expect { backend.project_info }.to raise_error(WebTranslateIt::Backend::Error, /doesn't accept API tokens yet.*Project settings → API.*legacy API key/)
    end

    it 'does not fall back to API v1 after a 403' do
      stub_request(:get, "#{api_base}/projects/12").to_return(error_response(403, 'api_tokens_not_enabled'))

      expect { backend.project_info }.to raise_error(WebTranslateIt::Backend::Error)
      expect(a_request(:any, %r{webtranslateit.com/api/projects})).not_to have_been_made
    end

    {
      401 => ['invalid_token', /revoked or has expired/],
      403 => ['insufficient_scope', /read-only token/],
      402 => ['organization_frozen', /Payment required: nope/]
    }.each do |status, (code, message)|
      it "stops with a clear message on a #{status} #{code}" do
        stub_request(:get, "#{api_base}/projects/12").to_return(error_response(status, code))

        expect { backend.project_info }.to raise_error(WebTranslateIt::Backend::Error, message)
      end
    end

    it 'gives the request id of a server error' do
      stub_request(:get, "#{api_base}/projects/12").to_return(error_response(500, 'internal_error'))

      expect { backend.project_info }.to raise_error(WebTranslateIt::Backend::Error, /HTTP 500.*request id req_1/)
    end
  end

  describe '#files' do
    before { stub_project }

    it 'follows the pages of the manifest of a locale' do
      stub_request(:get, "#{api_base}/projects/12/file_manifest").with(query: hash_including('locale' => 'fr', 'limit' => '1000'))
                                                                 .to_return(json_response(200, manifest_body([manifest_entry('a/fr.yml', checksum: 'aa')], has_more: true, next_cursor: 'c2')))
      stub_request(:get, "#{api_base}/projects/12/file_manifest").with(query: hash_including('cursor' => 'c2'))
                                                                 .to_return(json_response(200, manifest_body([manifest_entry('b/fr.yml', checksum: 'bb', file_id: 2)])))

      expect(backend.files(locale: 'fr').map(&:file_path)).to eq %w[a/fr.yml b/fr.yml]
    end

    it 'maps a manifest entry to a file of the source file' do
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'AB12', file_id: 5, up_to_date: false))
      file = backend.files(locale: 'fr').first

      expect([file.id, file.master_id, file.remote_checksum, file.fresh, file.digest]).to eq [5, 5, 'AB12', false, Digest::MD5]
    end

    it 'has no master for a source language file' do
      stub_manifest(manifest_entry('config/en.yml', locale: 'en', source: true))

      expect(backend.files(locale: 'en').first.master_id).to be_nil
    end

    it 'finds source files by path without reading the manifest' do
      stub_project
      stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'}).to_return(json_response(200, list_body([source_file_body(1, 'config/en.yml')])))
      file = backend.files(paths: ['config/en.yml']).first

      expect([file.id, file.locale, file.file_path]).to eq [1, 'en', 'config/en.yml']
      expect(a_request(:get, /file_manifest/)).not_to have_been_made
    end

    it 'scans the manifest for a path which is not a source file' do
      stub_request(:get, "#{api_base}/projects/12/files").with(query: {'path' => 'config/fr.yml'}).to_return(json_response(200, list_body([])))
      stub_manifest(manifest_entry('config/fr.yml', checksum: 'aa'), manifest_entry('other/fr.yml', checksum: 'bb', file_id: 2))

      expect(backend.files(paths: ['config/fr.yml']).map(&:file_path)).to eq ['config/fr.yml']
    end
  end

  describe '#download' do
    let(:file) { build_file('config/fr.yml', checksum: md5('fr: 1')) }

    it 'writes the file and reports OK' do
      stub_request(:get, content_url).to_return(status: 200, body: 'fr: 1', headers: {'ETag' => %("#{md5('fr: 1')}")})
      result = backend.download(file)

      expect(result.output.last).to include 'OK'
      expect(File.read('config/fr.yml')).to eq 'fr: 1'
    end

    it 'skips, without a request, a file which is up to date and matches the checksum' do
      write_local('config/fr.yml', 'fr: 1')
      result = backend.download(file)

      expect(result.output.last).to include 'Skipped'
      expect(a_request(:any, /./)).not_to have_been_made
    end

    it 'compares the checksum whatever its case' do
      write_local('config/fr.yml', 'fr: 1')
      file.remote_checksum = md5('fr: 1').upcase

      expect(backend.download(file).output.last).to include 'Skipped'
    end

    it 'asks again, with the checksum of the local copy, when the file is not up to date' do
      write_local('config/fr.yml', 'fr: 1')
      file.fresh = false
      stub = stub_request(:get, content_url).with(headers: {'If-None-Match' => %("#{md5('fr: 1')}")}).to_return(status: 304, headers: {'ETag' => %("#{md5('fr: 1')}")})

      expect(backend.download(file).output.last).to include 'Skipped'
      expect(stub).to have_been_requested
    end

    it 'rewrites the local copy when the server has something new' do
      write_local('config/fr.yml', 'old')
      file.fresh = false
      stub_request(:get, content_url).with(headers: {'If-None-Match' => %("#{md5('old')}")}).to_return(status: 200, body: 'fr: 2')
      backend.download(file)

      expect(File.read('config/fr.yml')).to eq 'fr: 2'
    end

    it 'downloads without a conditional header when forced' do
      write_local('config/fr.yml', 'fr: 1')
      stub = stub_request(:get, content_url).to_return(status: 200, body: 'forced')
      backend.download(file, force: true)

      expect(stub).to have_been_requested
      expect(a_request(:get, content_url).with { |req| req.headers.key?('If-None-Match') }).not_to have_been_made
    end

    it 'downloads when the manifest has no checksum yet' do
      file.remote_checksum = nil
      write_local('config/fr.yml', 'fr: 1')
      stub = stub_request(:get, content_url).to_return(status: 200, body: 'fr: 1')
      backend.download(file)

      expect(stub).to have_been_requested
    end

    it 'waits for a file which is being imported, then writes it' do
      stub_request(:get, content_url).to_return(error_response(409, 'file_not_ready', headers: {'Retry-After' => '1'}), {status: 200, body: 'fr: 1'})
      backend.download(file)

      expect(File.read('config/fr.yml')).to eq 'fr: 1'
      expect(sleeps).to eq [1]
    end

    it 'reports a file which stays busy as failed, and carries on' do
      stub_request(:get, content_url).to_return(error_response(409, 'file_not_ready', headers: {'Retry-After' => '1'}))
      result = backend.download(file)

      expect(result.success).to be false
      expect(result.output.last).to include 'still being imported'
    end

    it 'reports a missing file as failed without stopping' do
      stub_request(:get, content_url).to_return(error_response(404, 'not_found', message: 'File not found'))
      result = backend.download(file)

      expect([result.success, result.output.last]).to match [false, /File not found/]
    end

    it 'stops the whole command on a 401, which would repeat for every file' do
      stub_request(:get, content_url).to_return(error_response(401, 'invalid_token'))

      expect { backend.download(file) }.to raise_error(WebTranslateIt::Backend::Error, /revoked or has expired/)
    end

    it 'refuses a path which leads out of the project directory' do
      result = backend.download(build_file('../../etc/evil.yml', checksum: 'aa'))

      expect([result.success, result.output.last]).to match [false, /outside the project directory/]
      expect(a_request(:any, /./)).not_to have_been_made
    end
  end

  describe '#save' do
    it 'refuses a path which leads out of the project directory', :aggregate_failures do
      result = backend.save(build_file('../evil.yml'), 'x')

      expect([result.success, result.output.last]).to match [false, /outside the project directory/]
      expect(File).not_to exist('../evil.yml')
    end
  end

  describe '#archive' do
    let(:url) { "#{api_base}/projects/12/archives" }

    it 'reports the progress every 30 seconds' do
      stub_request(:post, url).to_return(json_response(202, archive_body(status: 'queued', files_total: 0)))
      stub_request(:get, "#{url}/5").to_return(*Array.new(40) { json_response(200, archive_body(status: 'processing', files_done: 1)) }, json_response(200, archive_body('zip')))
      stub_request(:get, "#{url}/5/content").to_return(status: 200, body: 'zip')

      expect { expect(backend.archive(nil)).to eq 'zip' }
        .to output("WebTranslateIt is building an archive of the files...\nWebTranslateIt is building an archive of the files... 1 of 2 files done.\n").to_stdout
    end

    it 'has none when the server does not know archives' do
      stub_request(:post, url).to_return(error_response(404, 'not_found', message: 'Not found'))

      expect { expect(backend.archive(%w[fr])).to be_nil }.to output(/Couldn't get an archive of the files: Not found/).to_stdout
    end
  end

  describe 'a rate limit' do
    let(:file) { build_file('config/fr.yml') }

    it 'says how long it will wait when that is more than 2 seconds' do
      stub_request(:get, content_url).to_return(error_response(429, 'rate_limited', headers: {'Retry-After' => '3'}), {status: 200, body: 'x'})

      expect { backend.download(file) }.to output(/\ARate limited\. Will retry in [34] seconds\.\n\z/).to_stdout
      expect(File.read('config/fr.yml')).to eq 'x'
    end

    it 'retries a short wait in silence' do
      stub_request(:get, content_url).to_return(error_response(429, 'rate_limited', headers: {'Retry-After' => '1'}), {status: 200, body: 'x'})

      expect { backend.download(file) }.not_to output.to_stdout
    end
  end

  describe '#upload' do
    let(:file) { build_file('config/fr.yml', master_id: nil, locale: 'en', checksum: md5('old')) }
    let(:source_url) { put_url(1, 'en') }

    before { write_local('config/fr.yml', "en: 1\n") }

    it 'sends the raw bytes and reports the segments added and updated' do
      stub_request(:put, source_url).with(body: "en: 1\n", headers: {'Content-Type' => 'application/octet-stream'}).to_return(json_response(202, import_body(status: 'queued')))
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body))

      expect(backend.upload(file).output.last).to include 'OK (3 segments added, 2 updated)'
    end

    it 'passes merge, ignore_missing and minor_changes as merge, keep_missing and minor_changes' do
      stub = stub_request(:put, content_url(1, 'en')).with(query: {'merge' => 'true', 'keep_missing' => 'true', 'minor_changes' => 'true'}).to_return(json_response(200, import_body(unchanged: true)))
      backend.upload(file, merge: true, ignore_missing: true, minor_changes: true)

      expect(stub).to have_been_requested
    end

    it 'counts the translations saved for a target file' do
      target = build_file('config/fr.yml', checksum: md5('old'))
      stub_request(:put, put_url).to_return(json_response(202, import_body(status: 'queued')))
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body))

      expect(backend.upload(target).output.last).to include 'OK (4 translations saved)'
    end

    it 'skips, without a request, a file whose checksum is the remote one' do
      file.remote_checksum = md5("en: 1\n")

      expect(backend.upload(file).output.last).to include 'Skipped'
      expect(a_request(:any, /./)).not_to have_been_made
    end

    it 'pushes a file with the same checksum when forced' do
      file.remote_checksum = md5("en: 1\n")
      stub = stub_request(:put, source_url).to_return(json_response(200, import_body(unchanged: true)))
      backend.upload(file, force: true)

      expect(stub).to have_been_requested
    end

    it 'reports an unchanged file when the server finds no difference' do
      stub_request(:put, source_url).to_return(json_response(200, import_body(unchanged: true)))

      expect(backend.upload(file).output.last).to include 'Skipped'
    end

    it 'fails a file which is not on disk, with the message of API v1' do
      FileUtils.rm_f('config/fr.yml')
      result = backend.upload(file)

      expect(result.output.last).to include "Can't push config/fr.yml. File doesn't exist locally."
    end

    it 'queues the import without waiting when asked not to wait' do
      stub_request(:put, source_url).to_return(json_response(202, import_body(id: 9, status: 'queued')))
      result = backend.upload(file, wait: false)

      expect(result.output.last).to include 'Accepted (import 9)'
      expect(a_request(:get, %r{/imports/})).not_to have_been_made
    end

    it 'reports a failed import with the line of each parse error, and fails' do
      issues = [{code: 'parse_error', message: 'mapping values are not allowed', line: 12}, {code: 'invalid_file', message: 'empty file', line: nil}]
      stub_request(:put, source_url).to_return(json_response(202, import_body(status: 'queued')))
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body(status: 'failed', errors: issues)))
      result = backend.upload(file)

      expect([result.success, result.output.last, result.notes]).to match [false, /Import failed/, ['line 12: mapping values are not allowed', 'empty file']]
    end

    it 'reports an import which does not end in time as of unknown outcome, and succeeds' do
      stub_request(:put, source_url).to_return(json_response(202, import_body(id: 7, status: 'queued')))
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body(status: 'processing')))
      result = backend.upload(file)

      expect([result.success, result.output.last]).to match [true, /outcome unknown \(import 7 still running\)/]
    end

    it 'reports an import which is already running on this file as failed' do
      busy = error_response(409, 'import_in_progress', message: 'Another import of this file is still running', details: [{code: 'import_in_progress', message: 'busy', import_id: 5}])
      stub_request(:put, source_url).to_return(busy)
      stub_request(:get, "#{api_base}/projects/12/imports/5").to_return(json_response(200, import_body(id: 5, status: 'succeeded')))
      result = backend.upload(file)

      expect([result.success, result.output.last]).to match [false, /Another import of this file is still running/]
    end

    it 'skips a translation of a file which is translated as a whole, without failing' do
      stub_request(:put, source_url).to_return(error_response(422, 'target_upload_not_allowed', message: 'Markdown is translated as a whole'))
      result = backend.upload(file)

      expect([result.success, result.output.last]).to match [true, /Skipped: translations of this format can't be uploaded/]
    end

    it 'reports a read-only token and stops' do
      stub_request(:put, source_url).to_return(error_response(403, 'insufficient_scope'))

      expect { backend.upload(file) }.to raise_error(WebTranslateIt::Backend::Error, /read-only token/)
    end
  end

  describe '#upload with a label' do
    let(:file) { build_file('config/fr.yml', checksum: md5('old')) }

    before { write_local('config/fr.yml', 'fr: 1') }

    it 'goes through API v1 with the same token, and says so once', :aggregate_failures do
      stub = stub_request(:put, 'https://webtranslateit.com/api/projects/12/files/1/locales/fr')
             .with(headers: {'Authorization' => "Bearer #{api_token}"}).to_return(status: 202, body: '')
      expect { 2.times { expect(backend.upload(file, label: 'release-4').output.last).to include 'Accepted' } }
        .to output(/\ANote: --label is not available in API v2 yet.*\n\z/).to_stdout
      expect(stub).to have_been_requested.twice
    end
  end

  describe '#upload_many' do
    let(:files) { [build_file('a/fr.yml', id: 1, checksum: 'x'), build_file('b/fr.yml', id: 2, checksum: 'x')] }
    let(:bad) { {status: 'failed', errors: [{code: 'parse_error', message: 'bad', line: 3}]} }

    before do
      files.each { |file| write_local(file.file_path, "#{file.id}: 1") }
      stub_request(:put, put_url(1)).to_return(json_response(202, import_body(id: 7, status: 'queued')))
      stub_request(:put, put_url(2)).to_return(json_response(202, import_body(id: 8, status: 'queued')))
    end

    # The list of imports, the newest first, as each poll finds it.
    def stub_imports(*polls)
      stub_request(:get, "#{api_base}/projects/12/imports?limit=500").to_return(*polls.map { |imports| json_response(200, list_body(imports)) })
    end

    it 'queues every upload, then waits for the imports together, with one request', :aggregate_failures do
      list = stub_imports([import_body(id: 8, **bad), import_body(id: 7)])
      seen = []
      results = backend.upload_many(files) { |file, result| seen << [file.id, result.success] }

      expect(results.map(&:success)).to eq [true, false]
      expect(seen).to eq [[1, true], [2, false]]
      expect(list).to have_been_requested.once
    end

    it 'keeps the notes of the failed import on its result' do
      stub_imports([import_body(id: 8, **bad), import_body(id: 7)])

      expect(backend.upload_many(files) { nil }.last.notes).to eq ['line 3: bad']
    end

    it 'polls once a second' do
      stub_imports([import_body(id: 8, status: 'processing'), import_body(id: 7, status: 'processing')], [import_body(id: 8), import_body(id: 7)])
      backend.upload_many(files) { nil }

      expect(sleeps).to eq [1.0]
    end

    it 'reports the imports still running when they do not end in time' do
      stub_imports([import_body(id: 8, status: 'processing'), import_body(id: 7, status: 'processing')])
      results = backend.upload_many(files) { nil }

      expect(results.map { |r| [r.success, r.output.last] }).to match [[true, /outcome unknown \(import 7 still running\)/], [true, /outcome unknown \(import 8 still running\)/]]
    end

    it 'fails only the files whose import is gone', :aggregate_failures do
      stub_imports([import_body(id: 8)])
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(error_response(404, 'not_found'))
      results = backend.upload_many(files) { nil }

      expect(results.map(&:success)).to eq [false, true]
      expect(results.first.output.last).to include 'import 7 is gone'
    end

    it 'does not say an import failed when the server cannot be asked', :aggregate_failures do
      stub_request(:get, "#{api_base}/projects/12/imports?limit=500").to_return(error_response(500, 'internal_error'))
      results = backend.upload_many(files) { nil }

      expect(results.map(&:success)).to eq [false, false]
      expect(results.map { |r| r.output.last }).to match [/outcome unknown \(import 7\): Server temp/, /outcome unknown \(import 8\): Server temp/]
    end

    it 'does not wait with --no-wait' do
      results = backend.upload_many(files, wait: false) { nil }

      expect(results.map { |r| r.output.last }).to all(include('Accepted'))
      expect(a_request(:get, %r{/imports/})).not_to have_been_made
    end

    it 'waits for the import of a single file as it goes' do
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body(id: 7)))

      files.first.master_id = nil

      expect(backend.upload_many([files.first]) { nil }.first.output.last).to include 'OK (3 segments added'
    end

    it 'does not poll for files which were skipped or failed straight away' do
      FileUtils.rm_f('b/fr.yml')
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body(id: 7)))
      results = backend.upload_many(files) { nil }

      expect(results.map { |r| r.output.last }).to match [/OK/, /doesn't exist locally/]
      expect(a_request(:get, %r{/imports/8})).not_to have_been_made
    end
  end

  describe '#create_file' do
    let(:file) { WebTranslateIt::TranslationFile.new(nil, 'config/en.yml', nil, api_token, digest: Digest::MD5) }

    before { write_local('config/en.yml', "en: 1\n") }

    it 'sends the path as it is and waits for the import' do
      stub_request(:post, "#{api_base}/projects/12/files").with(query: {'path' => 'config/my file.yml'}, body: "en: 1\n")
                                                          .to_return(json_response(201, {file: source_file_body(4, 'config/my file.yml'), file_import: import_body(status: 'queued')}))
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body))
      file.file_path = 'config/my file.yml'
      write_local('config/my file.yml', "en: 1\n")

      expect(backend.create_file(file).output.last).to include 'Created (3 segments)'
    end

    it 'reports a file which already exists' do
      stub_request(:post, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'}).to_return(error_response(409, 'duplicate_file'))
      result = backend.create_file(file)

      expect([result.success, result.output.last]).to match [false, /already exists/]
    end

    it 'reports a failed import with its parse errors' do
      stub_request(:post, "#{api_base}/projects/12/files").with(query: {'path' => 'config/en.yml'})
                                                          .to_return(json_response(201, {file: source_file_body(4, 'config/en.yml'), file_import: import_body(status: 'queued')}))
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body(status: 'failed', errors: [{code: 'parse_error', message: 'oops', line: 2}])))

      expect(backend.create_file(file).notes).to eq ['line 2: oops']
    end

    it 'fails a file which is not on disk' do
      FileUtils.rm_f('config/en.yml')

      expect(backend.create_file(file).output.last).to include "doesn't exist locally"
    end
  end

  describe '#delete_file' do
    let(:file) { build_file('config/en.yml', locale: 'en', master_id: nil, id: 3) }

    before { write_local('config/en.yml', 'en: 1') }

    it 'deletes the source file' do
      stub = stub_request(:delete, "#{api_base}/projects/12/files/3").to_return(status: 204)

      expect(backend.delete_file(file).success).to be true
      expect(stub).to have_been_requested
    end

    it 'fails while an import is running' do
      stub_request(:delete, "#{api_base}/projects/12/files/3").to_return(error_response(409, 'import_in_progress'))

      expect(backend.delete_file(file).success).to be false
    end

    it 'fails a file which is not on disk' do
      FileUtils.rm_f('config/en.yml')

      expect(backend.delete_file(file).output.last).to include "doesn't exist locally"
    end
  end

  describe '#rename_file' do
    let(:file) { build_file('config/en.yml', locale: 'en', master_id: nil, id: 3) }

    it 'renames the file with its translations, without sending any content' do
      stub = stub_request(:patch, "#{api_base}/projects/12/files/3").with(body: {path: 'app/en.yml', rename_translations: true}).to_return(json_response(200, source_file_body(3, 'app/en.yml')))

      expect(backend.rename_file(file, 'app/en.yml').success).to be true
      expect(stub).to have_been_requested
    end

    it 'waits for Retry-After and tries again when the file is locked', :aggregate_failures do
      busy = error_response(409, 'import_in_progress', message: 'locked by a download', headers: {'Retry-After' => '5'})
      stub_request(:patch, "#{api_base}/projects/12/files/3").to_return(busy, json_response(200, source_file_body(3, 'app/en.yml')))

      expect { expect(backend.rename_file(file, 'app/en.yml').success).to be true }.to output(/Another import is running\. Will retry in 5 seconds\./).to_stdout
      expect(sleeps).to eq [5]
    end

    it 'gives up on a file which stays locked, with the server message' do
      busy = error_response(409, 'import_in_progress', message: 'locked by a download', headers: {'Retry-After' => '5'})
      stub_request(:patch, "#{api_base}/projects/12/files/3").to_return(busy)
      result = nil

      expect { result = backend.rename_file(file, 'app/en.yml') }.to output(/Will retry in 5 seconds/).to_stdout
      expect([result.success, result.output.last, sleeps]).to match [false, /locked by a download/, [5, 5]]
    end

    it 'prints the server message when the extension may not change' do
      stub_request(:patch, "#{api_base}/projects/12/files/3").to_return(error_response(422, 'invalid_parameter', message: 'The extension cannot change', details: [{code: 'invalid_parameter', message: 'x', field: 'path'}]))

      expect(backend.rename_file(file, 'app/en.json').output.last).to include 'The extension cannot change'
    end

    it 'fails on a path which another file already has' do
      stub_request(:patch, "#{api_base}/projects/12/files/3").to_return(error_response(409, 'duplicate_file'))

      expect(backend.rename_file(file, 'app/en.yml').output.last).to include 'already exists'
    end
  end

  describe 'locales' do
    it 'adds a locale' do
      stub = stub_request(:post, "#{api_base}/projects/12/locales").with(body: {code: 'pt-BR'}).to_return(json_response(201, locale_body('pt-BR')))

      expect(backend.add_locale('pt-BR').success).to be true
      expect(stub).to have_been_requested
    end

    it 'reports a locale the project already has' do
      stub_request(:post, "#{api_base}/projects/12/locales").to_return(error_response(409, 'conflict', message: 'Locale fr already exists'))

      expect(backend.add_locale('fr').output.last).to include 'Locale fr already exists'
    end

    it 'removes a locale' do
      stub = stub_request(:delete, "#{api_base}/projects/12/locales/fr").to_return(status: 204)

      expect(backend.remove_locale('fr').success).to be true
      expect(stub).to have_been_requested
    end

    it 'waits and retries when an import runs in that language, then fails with the message' do
      busy = error_response(409, 'import_in_progress', message: 'an import is running', headers: {'Retry-After' => '2'})
      stub_request(:delete, "#{api_base}/projects/12/locales/fr").to_return(busy)
      result = backend.remove_locale('fr')

      expect([result.success, result.output.last, sleeps]).to match [false, /an import is running/, [2, 2]]
    end

    it 'does not remove the source locale' do
      stub_request(:delete, "#{api_base}/projects/12/locales/en").to_return(error_response(409, 'conflict', message: 'The source language cannot be deleted'))

      expect(backend.remove_locale('en').success).to be false
    end
  end

  describe '#stats' do
    it 'gives the counts under the names of API v1, source language first' do
      body = {file_id: nil, data: [stats_entry('en', source: true), stats_entry('fr', total: 10, untranslated: 4, unproofread: 3, unverified: 1, proofread: 2)]}
      stub_request(:get, "#{api_base}/projects/12/stats").to_return(json_response(200, body))

      expect(backend.stats(nil)['fr']).to eq(
        'count_strings' => 10, 'count_strings_to_translate' => 4, 'count_strings_to_proofread' => 3, 'count_strings_to_verify' => 1, 'count_strings_done' => 2
      )
    end

    it 'counts one file when given its id' do
      stub = stub_request(:get, "#{api_base}/projects/12/stats").with(query: {'file_id' => '5'}).to_return(json_response(200, {file_id: 5, data: [stats_entry('fr')]}))

      expect(backend.stats(5).keys).to eq ['fr']
      expect(stub).to have_been_requested
    end
  end

  describe 'a stats request which takes too long' do
    it 'stops with the advice of the server' do
      stub_request(:get, "#{api_base}/projects/12/stats").to_return(error_response(503, 'service_unavailable', message: 'This took too long. Ask for less, for example for one file only.'))

      expect { backend.stats(nil) }.to raise_error(WebTranslateIt::Backend::Error, /Ask for less, for example for one file only/)
    end
  end

  describe '#remote_content' do
    it 'gives the bytes of the file' do
      stub_request(:get, content_url).to_return(status: 200, body: 'fr: 1')

      expect(backend.remote_content(build_file('config/fr.yml'))).to eq 'fr: 1'
    end

    it 'gives nothing for a file which is not there' do
      stub_request(:get, content_url).to_return(error_response(404, 'not_found'))

      expect(backend.remote_content(build_file('config/fr.yml'))).to be_nil
    end
  end

  describe 'debugging' do
    it 'logs the requests to stderr with the Authorization header redacted, under --debug' do
      WebTranslateIt::Connection.turn_debug_on
      stub_project
      expect { backend.project_info }.to output(/--> GET .*Authorization: \[REDACTED\]/m).to_stderr
    ensure
      WebTranslateIt::Connection.instance_variable_set(:@debug, false)
    end

    it 'never prints the token under --debug' do
      WebTranslateIt::Connection.turn_debug_on
      stub_project
      expect { backend.project_info }.not_to output(/#{api_token}/).to_stderr
    ensure
      WebTranslateIt::Connection.instance_variable_set(:@debug, false)
    end

    it 'adds the request id to every error under --debug' do
      WebTranslateIt::Connection.turn_debug_on
      stub_request(:get, "#{api_base}/projects/12").to_return(error_response(404, 'not_found', message: 'Project not found'))

      expect { backend.project_info }.to raise_error(WebTranslateIt::Backend::Error, /Project not found \(request id req_1\)/).and output.to_stderr
    ensure
      WebTranslateIt::Connection.instance_variable_set(:@debug, false)
    end
  end

  describe 'proxy' do
    around do |example|
      saved = %w[http_proxy https_proxy HTTPS_PROXY].to_h { |name| [name, ENV.delete(name)] }
      example.run
    ensure
      saved.each { |name, value| value ? ENV[name] = value : ENV.delete(name) }
    end

    it 'follows http_proxy, as the v1 connection does' do
      ENV['http_proxy'] = 'http://proxy.example:3128'

      expect(backend.send(:proxy_from_env)).to eq 'http://proxy.example:3128'
    end

    it 'leaves the proxy to the environment when https_proxy is set' do
      ENV['http_proxy'] = 'http://proxy.example:3128'
      ENV['https_proxy'] = 'http://secure.example:3128'

      expect(backend.send(:proxy_from_env)).to be_nil
    end
  end
end
