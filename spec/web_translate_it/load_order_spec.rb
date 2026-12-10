# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'rbconfig'

# The CLI defines WebTranslateIt::String, ::Term and ::Translation; the SDK lives in WebTranslateIt::SDK
# and its generated code resolves `String` and friends from there. Neither may shadow the other,
# whichever is loaded first.
describe 'loading the CLI and the SDK together' do # rubocop:disable RSpec/DescribeClass
  let(:lib) { File.expand_path('../../lib', __dir__) }
  let(:checks) do
    <<~RUBY
      abort 'CLI String lost' unless WebTranslateIt::String < WebTranslateIt::ApiResource
      abort 'CLI Term lost' unless WebTranslateIt::Term < WebTranslateIt::ApiResource
      abort 'CLI Translation lost' unless WebTranslateIt::Translation < WebTranslateIt::TranslationBase
      abort 'Ruby String shadowed' if ::String.equal?(WebTranslateIt::String)
      abort 'SDK model shadowed' if WebTranslateIt::SDK::Generated::Translation.equal?(WebTranslateIt::Translation)
      token = WebTranslateIt::SDK::Client.new(token: 'wti_x').tokens.get_token
      abort "bad token \#{token.inspect}" unless token.owner_id == 12 && token.name == 'ci'
      abort 'a CLI string cannot be built' unless WebTranslateIt::String.new({'id' => 1, 'key' => 'k'}).key == 'k'
      puts 'ok'
    RUBY
  end
  let(:stub) do
    <<~RUBY
      require 'webmock'
      include WebMock::API
      WebMock.enable!
      stub_request(:get, 'https://webtranslateit.com/api/v2/token').to_return(
        status: 200, headers: {'Content-Type' => 'application/json'},
        body: '{"id":1,"name":"ci","kind":"integration","scope":"write","prefix":"wti_iw","owner_type":"project","owner_id":12,"organization_id":3,"expires_at":null,"created_at":"2026-12-01T10:00:00Z"}'
      )
    RUBY
  end

  def run_ruby(*requires)
    script = [*requires.map { |name| "require '#{name}'" }, "require 'web_translate_it/backend/v2'", stub, checks].join("\n")
    Open3.capture2e(RbConfig.ruby, "-I#{lib}", '-e', script)
  end

  it 'works with the SDK loaded before the CLI' do
    output, status = run_ruby('webtranslateit/sdk', 'web_translate_it')

    expect([output.strip.lines.last, status.success?]).to eq ['ok', true]
  end

  it 'works with the CLI loaded before the SDK' do
    output, status = run_ruby('web_translate_it', 'webtranslateit/sdk')

    expect([output.strip.lines.last, status.success?]).to eq ['ok', true]
  end

  it 'does not load the SDK for API v1' do
    script = "require 'web_translate_it'; WebTranslateIt::Backend.for('proj_key'); puts defined?(WebTranslateIt::SDK::Client).inspect"
    output, = Open3.capture2e(RbConfig.ruby, "-I#{lib}", '-e', script)

    expect(output.strip).to eq 'nil'
  end
end
