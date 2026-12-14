# frozen_string_literal: true

require 'spec_helper'
require 'web_translate_it/backend/v2'
require 'support/api_v2'
require 'tmpdir'

# What a command can rely on, whichever API the project is reached through. Each context below
# says how its backend is reached and answers the same questions.
RSpec.shared_examples 'a backend' do
  let(:digest) { backend.digest || Digest::SHA1 }
  let(:file) do
    WebTranslateIt::TranslationFile.new(1, 'config/fr.yml', 'fr', key, remote_checksum: digest.hexdigest('fr: 1'), fresh: true, master_id: 1, digest: backend.digest)
  end

  around do |example|
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  end

  def write(path, content)
    FileUtils.mkpath(File.dirname(path))
    File.write(path, content)
  end

  it 'downloads a file which is missing locally' do
    stub_download(200, 'fr: 1')
    result = backend.download(file)

    expect(result.success).to be true
    expect(File.read('config/fr.yml')).to eq 'fr: 1'
  end

  it 'skips a file which matches the remote checksum, without a request' do
    write('config/fr.yml', 'fr: 1')

    expect(backend.download(file).output.last).to include 'Skipped'
    expect(a_request(:any, /./)).not_to have_been_made
  end

  it 'downloads again when forced' do
    write('config/fr.yml', 'fr: 1')
    stub_download(200, 'fr: forced')
    backend.download(file, force: true)

    expect(File.read('config/fr.yml')).to eq 'fr: forced'
  end

  it 'reports a download which fails with the reason, and does not raise' do
    stub_download(404, '{"error":"Locale not found","error_description":"x"}')

    expect(backend.download(file).output.last).to include('Locale not found')
  end

  it 'gives the bytes of a remote file' do
    stub_download(200, 'fr: 1')

    expect(backend.remote_content(file)).to eq 'fr: 1'
  end

  it 'does not push a file which is missing locally' do
    result = backend.upload(file)

    expect(result.output.last).to include "Can't push config/fr.yml. File doesn't exist locally."
    expect(a_request(:any, /./)).not_to have_been_made
  end

  it 'does not push a file which matches the remote checksum' do
    write('config/fr.yml', 'fr: 1')

    expect(backend.upload(file).output.last).to include 'Skipped'
  end

  it 'pushes a changed file' do
    write('config/fr.yml', 'fr: 2')
    stub_upload

    expect(backend.upload(file).success).to be true
  end

  it 'does not delete a master file which is missing locally' do
    expect(backend.delete_file(file).output.last).to include "Master file config/fr.yml doesn't exist locally!"
  end

  it 'deletes a master file' do
    write('config/fr.yml', 'fr: 1')
    stub_delete

    expect(backend.delete_file(file).success).to be true
  end

  it 'adds and removes a locale' do
    stub_locales

    expect([backend.add_locale('it').success, backend.remove_locale('it').success]).to eq [true, true]
  end

  it 'describes the project with its name, source locale and target locales' do
    stub_project_info
    info = backend.project_info

    expect([info['name'], info['source_locale']['code'], info['target_locales'].map { |l| l['code'] } - ['en']]).to eq ['Frontend', 'en', %w[fr]]
  end

  it 'counts the segments of each locale under the names of API v1' do
    stub_stats

    expect(backend.stats(nil)).to eq('fr' => {'count_strings' => 10, 'count_strings_to_translate' => 4, 'count_strings_to_proofread' => 3,
                                              'count_strings_to_verify' => 1, 'count_strings_done' => 2})
  end

  it 'yields itself, or an equivalent, from a session and returns what the block returns' do
    expect(backend.session(&:api_version)).to eq backend.api_version
  end
end

describe 'WebTranslateIt::Backend contract' do # rubocop:disable RSpec/DescribeClass
  context 'with API v1' do
    subject(:backend) { WebTranslateIt::Backend::V1.new('proj_pvt_key', connection: WebTranslateIt::Connection.new('proj_pvt_key')) }

    let(:key) { 'proj_pvt_key' }
    let(:v1_url) { 'https://webtranslateit.com/api/projects/current' }

    def stub_download(status, body)
      stub_request(:get, "#{v1_url}/files/1/locales/fr").to_return(status: status, body: body)
    end

    def stub_upload
      stub_request(:put, "#{v1_url}/files/1/locales/fr").to_return(status: 202, body: '')
    end

    def stub_delete
      stub_request(:delete, "#{v1_url}/files/1").to_return(status: 200, body: '')
    end

    def stub_locales
      stub_request(:post, "#{v1_url}/locales").to_return(status: 201, body: '{}')
      stub_request(:delete, "#{v1_url}/locales/it").to_return(status: 200, body: '')
    end

    def stub_project_info
      project = {'project' => {'name' => 'Frontend', 'source_locale' => {'code' => 'en'}, 'target_locales' => [{'code' => 'fr'}], 'project_files' => []}}
      stub_request(:get, v1_url).to_return(status: 200, body: project.to_json)
    end

    def stub_stats
      stats = {'fr' => {'count_strings' => 10, 'count_strings_to_translate' => 4, 'count_strings_to_proofread' => 3, 'count_strings_to_verify' => 1, 'count_strings_done' => 2}}
      stub_request(:get, "#{v1_url}/stats").to_return(status: 200, body: stats.to_json)
    end

    it_behaves_like 'a backend'
  end

  context 'with API v2' do
    include ApiV2Helpers

    subject(:backend) { build_v2 }

    let(:key) { api_token }

    def stub_download(status, body)
      answer = status == 200 ? {status: 200, body: body} : error_response(status, 'not_found', message: JSON.parse(body)['error'])
      stub_request(:get, content_url).to_return(answer)
    end

    def stub_upload
      stub_request(:put, /#{Regexp.escape(content_url)}/).to_return(json_response(202, import_body(status: 'queued')))
      stub_request(:get, "#{api_base}/projects/12/imports/7").to_return(json_response(200, import_body))
    end

    def stub_delete
      stub_request(:delete, "#{api_base}/projects/12/files/1").to_return(status: 204)
    end

    def stub_locales
      stub_request(:post, "#{api_base}/projects/12/locales").to_return(json_response(201, locale_body('it')))
      stub_request(:delete, "#{api_base}/projects/12/locales/it").to_return(status: 204)
    end

    def stub_project_info
      stub_project(targets: %w[fr])
    end

    def stub_stats
      entry = stats_entry('fr', total: 10, untranslated: 4, unproofread: 3, unverified: 1, proofread: 2)
      stub_request(:get, "#{api_base}/projects/12/stats").to_return(json_response(200, {file_id: nil, data: [entry]}))
    end

    it_behaves_like 'a backend'
  end
end
