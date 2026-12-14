# frozen_string_literal: true

require 'spec_helper'
require 'stringio'

describe WebTranslateIt::Connection::RedactedOutput do # rubocop:disable RSpec/MultipleDescribes
  subject(:output) { described_class.new(sink, 'proj_pvt_secret') }

  let(:sink) { StringIO.new }

  def written(text)
    output << text
    sink.string
  end

  it 'hides a bearer token' do
    expect(written(%("Authorization: Bearer wti_iw_Ab12Cd34\\r\\n"))).to eq %("Authorization: Bearer [REDACTED]\\r\\n")
  end

  it 'hides the value of an Authorization header whatever its scheme' do
    expect(written('authorization: Basic dXNlcjpwYXNz')).to eq 'authorization: Basic [REDACTED]'
  end

  it 'hides a legacy key in the path' do
    expect(written('POST /api/projects/proj_pvt_abc123/files HTTP/1.1')).to eq 'POST /api/projects/[REDACTED]/files HTTP/1.1'
  end

  it 'hides the api key wherever it appears' do
    expect(written('key=proj_pvt_secret&x=1')).to eq 'key=[REDACTED]&x=1'
  end

  it 'keeps the paths which carry no secret', :aggregate_failures do
    expect(written('GET /api/projects/current/files HTTP/1.1')).to eq 'GET /api/projects/current/files HTTP/1.1'
    expect(written("\nGET /api/projects/12/stats HTTP/1.1")).to end_with 'GET /api/projects/12/stats HTTP/1.1'
  end

  it 'can be written to like a debug output' do
    expect(output << 'a').to be output
  end
end

describe WebTranslateIt::Connection do
  after { described_class.instance_variable_set(:@debug, false) }

  it 'hands Net::HTTP a redacting output for its debug stream, with the api key to hide' do
    described_class.turn_debug_on
    received = nil
    # rubocop:disable-next RSpec/AnyInstance
    allow_any_instance_of(Net::HTTP).to receive(:set_debug_output) { |_http, io| received = io }
    described_class.new('proj_pvt_secret')

    expect(received).to be_a(described_class::RedactedOutput)
    expect(received.redact('x proj_pvt_secret y')).to eq 'x [REDACTED] y'
  end
end
