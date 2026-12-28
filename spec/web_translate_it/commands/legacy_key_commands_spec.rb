# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

# What API v1 refuses must not look like a success to the commands.
describe 'WebTranslateIt::Commands with a legacy key' do # rubocop:disable RSpec/DescribeClass
  let(:base_url) { 'https://webtranslateit.com/api/projects/current' }
  let(:configuration) do
    config = WebTranslateIt::Configuration.allocate
    config.api_key = 'proj_key'
    config.files = [build_file(1, 'en.yml', 'en'), build_file(2, 'fr.yml', 'fr', master_id: 1)]
    config.source_locale = 'en'
    config.target_locales = ['fr']
    config.ignore_locales = []
    config.needed_locales = []
    config
  end

  def build_file(id, path, locale, master_id: nil)
    WebTranslateIt::TranslationFile.new(id, path, locale, 'proj_key', remote_checksum: 'x', master_id: master_id)
  end

  def run(klass, *parameters)
    klass.new(configuration, {}, parameters).call
  end

  around do |example|
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  end

  it 'mv deletes nothing when the rename is refused', :aggregate_failures do
    %w[en.yml fr.yml].each { |path| File.write(path, 'a: 1') }
    allow(WebTranslateIt::Util::Prompt).to receive(:ask_yes_no).and_return(true) if defined?(WebTranslateIt::Util::Prompt)
    allow(Prompt).to receive(:ask_yes_no).and_return(true) if defined?(Prompt)
    stub_request(:put, "#{base_url}/files/1/locales/en").to_return(status: 422, body: '{"error":"Name is taken"}')

    expect { expect(run(WebTranslateIt::Commands::Mv, 'en.yml', 'new.yml')).to be false }.to output(/Name is taken/).to_stdout
    expect(Dir.children('.')).to contain_exactly('en.yml', 'fr.yml')
  end

  it 'addlocale says in one line why a locale was refused' do
    stub_request(:post, "#{base_url}/locales").to_return(status: 422, body: '{"error":"Unknown locale"}')

    expect { expect(run(WebTranslateIt::Commands::Addlocale, 'zz')).to be false }.to output(/Unknown locale/).to_stdout
  end
end
