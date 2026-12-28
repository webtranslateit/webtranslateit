# frozen_string_literal: true

# Fixtures and stubs for the API v2 answers the specs need. Included in the specs which
# talk to API v2 through the SDK.
module ApiV2Helpers

  BASE = 'https://webtranslateit.com/api/v2'
  API_TOKEN = 'wti_iw_secret'

  def api_base
    BASE
  end

  def api_token
    API_TOKEN
  end

  def json_response(status, body, headers = {})
    {status: status, body: JSON.generate(body), headers: {'Content-Type' => 'application/json'}.merge(headers)}
  end

  def error_response(status, code, message: 'nope', headers: {}, details: [])
    json_response(status, {error: {type: 'invalid_request_error', code: code, message: message, request_id: 'req_1', details: details}}, headers)
  end

  def token_body(owner_type: 'project', owner_id: 12)
    {id: 1, name: 'ci', kind: 'integration', scope: 'write', prefix: 'wti_iw_Ab12', owner_type: owner_type, owner_id: owner_id,
     organization_id: 3, expires_at: nil, created_at: '2026-12-01T10:00:00Z'}
  end

  def project_body(id: 12, name: 'Frontend', source: 'en', file_count: 2)
    {id: id, name: name, organization_id: 3, source_locale_code: source, api_tokens_enabled: true, file_count: file_count,
     segment_count: 10, created_at: '2026-12-01T10:00:00Z', updated_at: '2026-12-01T10:00:00Z'}
  end

  def locale_body(code, source: false)
    {id: code.sum, code: code, name: code.upcase, source: source, direction: 'ltr', parent_code: nil, plural_forms: %w[one other]}
  end

  def list_body(items, has_more: false, next_cursor: nil, **extra)
    {data: items, has_more: has_more, next_cursor: next_cursor}.merge(extra)
  end

  def manifest_entry(path, checksum: nil, file_id: 1, locale: 'fr', source: false, up_to_date: true)
    {file_id: file_id, locale_code: locale, path: path, source: source, checksum: checksum, size: 1, up_to_date: up_to_date,
     import_status: 'idle', content_changed_at: '2026-12-01T10:00:00Z'}
  end

  def manifest_body(entries, **page)
    list_body(entries, generated_at: '2026-12-01T10:00:00Z', **page)
  end

  def source_file_body(id, path)
    {id: id, path: path, format: 'yml', segment_count: 3, created_at: '2026-12-01T10:00:00Z', updated_at: '2026-12-01T10:00:00Z'}
  end

  def import_body(id: 7, status: 'succeeded', **extra)
    {id: id, file_id: 1, locale_code: 'en', path: 'config/en.yml', status: status, errors: [], unchanged: false,
     segments_created: 3, segments_updated: 2, segments_obsoleted: 0, translations_saved: 4,
     created_by: {type: 'system', id: nil, name: nil}, created_at: '2026-12-01T10:00:00Z'}.merge(extra)
  end

  def archive_body(content = nil, status: 'succeeded', **extra)
    {id: 5, project_id: 12, status: status, locale_codes: %w[de fr], files_total: 2, files_done: 0, size: content&.bytesize,
     checksum: content && Digest::MD5.hexdigest(content), skipped_files: [], error: nil, created_at: '2026-12-01T10:00:00Z',
     started_at: nil, finished_at: nil, expires_at: nil}.merge(extra)
  end

  def zip_of(entries)
    Zip::OutputStream.write_buffer { |zip| entries.each { |name, content| zip.put_next_entry(name) && zip.write(content) } }.string
  end

  def stats_entry(code, source: false, total: 10, untranslated: 0, unproofread: 0, unverified: 0, proofread: 10)
    counts = {total: total, untranslated: untranslated, unproofread: unproofread, unverified: unverified, proofread: proofread, hidden: 0, obsolete: 0}
    {locale_code: code, name: code, source: source, computed_at: nil, segments: counts, words: counts, characters: counts}
  end

  # The stubs of a project token for project 12, which `Backend::V2` needs to start.
  def stub_project_token
    stub_request(:get, "#{api_base}/token").to_return(json_response(200, token_body))
  end

  def stub_project(source: 'en', targets: %w[fr de], file_count: 2)
    stub_request(:get, "#{api_base}/projects/12").to_return(json_response(200, project_body(source: source, file_count: file_count)))
    locales = [locale_body(source, source: true)] + targets.map { |code| locale_body(code) }
    stub_request(:get, "#{api_base}/projects/12/locales").to_return(json_response(200, list_body(locales)))
  end

  def stub_manifest(*entries, **query)
    stub_request(:get, "#{api_base}/projects/12/file_manifest").with(query: hash_including(query)).to_return(json_response(200, manifest_body(entries)))
  end

  def content_url(file_id = 1, locale = 'fr')
    "#{api_base}/projects/12/files/#{file_id}/locales/#{locale}/content"
  end

  def sleeps
    @sleeps
  end

  # A V2 backend whose retries do not sleep. `sleeps` collects what it would have slept.
  def build_v2(project_id: 12, **client_options)
    @sleeps = []
    @now = 0.0
    sleeper = lambda { |seconds|
      @sleeps << seconds
      @now += seconds
    }
    WebTranslateIt::Backend::V2.new(api_token, project_id: project_id, client_options: {sleeper: sleeper, clock: -> { @now }, **client_options})
  end

  def write_local(path, content)
    FileUtils.mkpath(File.dirname(path))
    File.write(path, content)
  end

end
