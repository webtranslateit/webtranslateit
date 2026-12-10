# frozen_string_literal: true

require 'spec_helper'

describe WebTranslateIt::Backend do
  around do |example|
    previous = ENV.delete('WTI_API_VERSION')
    example.run
  ensure
    previous.nil? ? ENV.delete('WTI_API_VERSION') : ENV['WTI_API_VERSION'] = previous
  end

  describe '.for' do
    it 'uses API v2 for a wti_ API token' do
      expect(described_class.for('wti_iw_secret')).to be_a(described_class::V2)
    end

    it 'uses API v1 for a legacy project API key' do
      expect(described_class.for('proj_pvt_key')).to be_a(described_class::V1)
    end

    it 'uses API v1 when there is no key' do
      expect(described_class.for(nil)).to be_a(described_class::V1)
    end

    it 'passes the project id on to API v2' do
      expect(described_class.for('wti_iw_secret', project_id: '12').project_id).to eq 12
    end
  end

  describe '.version_for' do
    {
      ['wti_iw_secret', nil, nil] => 2,
      ['proj_pvt_key', nil, nil] => 1,
      ['wti_iw_secret', 1, nil] => 1,
      ['wti_iw_secret', '1', nil] => 1,
      ['proj_pvt_key', nil, '1'] => 1,
      ['wti_iw_secret', nil, '2'] => 2,
      ['wti_iw_secret', ' ', nil] => 2
    }.each do |(key, configured, env), version|
      it "is #{version} for key #{key}, api_version #{configured.inspect} and WTI_API_VERSION #{env.inspect}" do
        ENV['WTI_API_VERSION'] = env if env
        expect(described_class.version_for(key, configured)).to eq version
      end
    end

    it 'lets the environment variable win over the configuration file' do
      ENV['WTI_API_VERSION'] = '2'
      expect(described_class.version_for('wti_iw_secret', 1)).to eq 2
    end

    it 'treats an empty environment variable as unset' do
      ENV['WTI_API_VERSION'] = ''
      expect(described_class.version_for('wti_iw_secret', 1)).to eq 1
    end

    it 'refuses API v2 for a legacy key' do
      expect { described_class.version_for('proj_pvt_key', 2) }
        .to raise_error(described_class::Error, /API v2 needs an API token \(wti_…\)/)
    end

    it 'refuses a version which is neither 1 nor 2' do
      ENV['WTI_API_VERSION'] = '3'
      expect { described_class.version_for('wti_iw_secret') }.to raise_error(described_class::Error, /must be 1 or 2, got `3`/)
    end
  end

  describe '.wrap' do
    it 'keeps a backend as it is' do
      backend = described_class::V1.new('key')
      expect(described_class.wrap(backend)).to be backend
    end

    it 'wraps an open connection in a v1 backend' do
      expect(described_class.wrap(instance_double(WebTranslateIt::Connection))).to be_a(described_class::V1)
    end
  end

  describe 'supports?' do
    it 'tells API v1 from API v2' do
      v2 = described_class.for('wti_iw_secret')
      expect([described_class::V1.new.supports?(:archive), v2.supports?(:archive), v2.supports?(:batch_wait)]).to eq [true, false, true]
    end
  end
end
