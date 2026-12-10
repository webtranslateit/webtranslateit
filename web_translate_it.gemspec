# frozen_string_literal: true

Gem::Specification.new do |s|
  s.name        = 'web_translate_it'
  s.version     = '4.0.0'
  s.required_ruby_version = '>= 3.3'
  s.summary     = 'A CLI tool to sync locale files with WebTranslateIt.com.'
  s.description = 'A Command Line Interface tool to push and pull language files to WebTranslateIt.com.'
  s.email       = 'support@webtranslateit.com'
  s.homepage    = 'https://webtranslateit.com'
  s.authors     = ['Edouard Briere']

  s.files       = Dir['history.md', 'license', 'readme.md', 'version', 'examples/**/*', 'lib/**/*', 'generators/**/*', 'bin/**/*', 'man/**/*']

  s.add_dependency 'json', '>= 2.5', '< 4'
  s.add_dependency 'optimist', '~> 3.0'
  s.add_dependency 'rubyzip', '>= 2.3', '< 4'
  s.add_dependency 'webtranslateit-sdk', '~> 0.2.0'

  s.rdoc_options     = ['--main', 'readme.md']
  s.extra_rdoc_files = ['history.md', 'readme.md']

  s.license = 'MIT'

  s.require_path       = 'lib'
  s.bindir             = 'bin'
  s.executables        = 'wti'

  s.metadata = {
    'rubygems_mfa_required' => 'true',
    'bug_tracker_uri' => 'https://github.com/webtranslateit/webtranslateit/issues',
    'changelog_uri' => 'https://github.com/webtranslateit/webtranslateit/blob/master/history.md',
    'documentation_uri' => 'https://github.com/webtranslateit/webtranslateit#readme',
    'homepage_uri' => 'https://webtranslateit.com',
    'source_code_uri' => 'https://github.com/webtranslateit/webtranslateit',
    'wiki_uri' => 'https://github.com/webtranslateit/webtranslateit/wiki'
  }
end
