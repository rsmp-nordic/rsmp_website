require_relative 'support/compliance_fixtures'

describe RSMP::Website::Compliance::Collector do
  it 'uses the most recent collection at least twenty hours ago, including after repeated manual runs' do
    first = Time.utc(2026, 6, 17, 7)
    next_day = first + 25 * 3600
    before = ComplianceFixtures.report(at: first.iso8601)
    after = ComplianceFixtures.report(sxl: '1.0.15', at: next_day.iso8601)
    late = ComplianceFixtures.report(id: 43, at: (next_day - 60).iso8601)
    [before, after, late].each { |report| report['test_outcomes'] = { 'a' => 'passed' } }
    source = ComplianceFixtures::Reports.new([before])
    Dir.mktmpdir do |dir|
      options = { github: source, website_dir: dir, data_dir: File.join(dir, 'data'), source_repo: 'example/devices' }
      collect = lambda do |at|
        subject.new(**options, now: at).collect
        JSON.parse(File.read(File.join(dir, '_data/compliance/traffic.json'))).first
      end

      initial = collect.call(first)
      expect(initial['from']).to be == (first - 24 * 3600).iso8601
      expect(initial.dig('groups', 'all', 'tests_run')).to be == 1

      retry_time = first + 19 * 3600
      expect(collect.call(retry_time)['from']).to be == (retry_time - 24 * 3600).iso8601

      source.reports = [after]
      daily = collect.call(next_day)
      expect(daily.values_at('from', 'to')).to be == [first.iso8601, next_day.iso8601]
      expect(daily.dig('groups', 'all', 'tests_run')).to be == 1

      source.reports = [late]
      10.times { |minute| collect.call(next_day + (minute + 1) * 60) }
      manual = collect.call(next_day + 600)
      expect(manual.values_at('from', 'to')).to be == [first.iso8601, (next_day + 600).iso8601]
      expect(manual.dig('groups', 'all', 'tests_run')).to be == 2

      following = collect.call(next_day + 20 * 3600 + 60)
      expect(following['from']).to be == (next_day + 60).iso8601
      expect(following.dig('groups', 'all', 'tests_run')).to be == 0
    end
  end

  it 'preserves published traffic outside the lookback of a full rebuild' do
    first = Time.utc(2026, 12, 1, 8)
    source = ComplianceFixtures::Reports.new([])
    Dir.mktmpdir do |dir|
      options = { github: source, website_dir: dir, data_dir: File.join(dir, 'data'), source_repo: 'example/devices' }
      stats = File.join(dir, '_data/compliance/traffic.json')
      3.times do |day|
        at = first + day * 86_400
        report = ComplianceFixtures.report(id: day + 1, at: (at - 3600).iso8601)
        report['test_outcomes'] = { 'a' => 'passed' }
        source.reports = [report]
        subject.new(**options, now: at).collect
      end
      previous = JSON.parse(File.read(stats))
      source.reports.first['test_outcomes']['b'] = 'errored'
      subject.new(**options, now: first + 2 * 86_400, full: true, lookback_days: 1).collect
      rebuilt = JSON.parse(File.read(stats))
      expect(rebuilt.first.dig('groups', 'all', 'tests_run')).to be == 2
      expect(rebuilt.drop(1)).to be == previous.drop(1)

      # The lookback now starts halfway through the most recently published window.
      later = first + 2 * 86_400 + 12 * 3600
      subject.new(**options, now: later, full: true, lookback_days: 1).collect
      partial = JSON.parse(File.read(stats))
      expect(partial.first.values_at('from', 'to')).to be == [(later - 86_400).iso8601, later.iso8601]
      expect(partial.drop(1).map { |period| period['groups'] }).to be == rebuilt.map { |period| period['groups'] }
    end
  end

  it 'backfills traffic once and totals scheduled reports by completion time and tested role' do
    at = '2026-06-16T19:00:00Z'
    site = ComplianceFixtures.report(at: '2026-06-17T00:05:00Z', status: 'failed')
    site.merge!('report_artifact_id' => 101, 'workflow_started_at' => at)
    site['test_outcomes'] = { 'a' => 'passed', 'b' => 'failed', 'c' => 'skipped' }
    site['traffic'] = {
      'sent' => { 'by_type' => { 'Version' => { 'count' => 2, 'payload_bytes' => 400 } } },
      'received' => { 'by_type' => {} }
    }
    supervisor = ComplianceFixtures.report(id: 43).merge('report_artifact_id' => 102, 'workflow_started_at' => at)
    supervisor['target'] = { 'id' => 'central', 'kind' => 'supervisor', 'name' => 'Central' }
    supervisor['test_outcomes'] = { 'a' => 'passed', 'b' => 'errored', 'c' => 'skipped' }
    supervisor['traffic'] = {
      'sent' => { 'by_type' => { 'Version' => { 'count' => 1, 'payload_bytes' => 50 } } },
      'received' => { 'by_type' => { 'Version' => { 'count' => 1, 'payload_bytes' => 150 } } }
    }
    legacy = ComplianceFixtures.report(id: 44).merge('report_artifact_id' => 103, 'workflow_started_at' => at)
    pr = site.merge('run' => site['run'].merge('id' => 45), 'workflow' => { 'event' => 'pull_request' },
                    'report_artifact_id' => 104)
    source = ComplianceFixtures::Reports.new([site, supervisor, legacy, pr])
    Dir.mktmpdir do |dir|
      collector = subject.new(github: source, website_dir: dir, data_dir: File.join(dir, 'data'),
                              source_repo: 'example/devices', now: Time.utc(2026, 6, 17, 8))
      collector.collect
      path = File.join(dir, 'data/runs/demo/42-1.json')
      record = JSON.parse(File.read(path))
      record['cells'].first.delete('traffic') # existing cache written by the previous collector
      File.write(path, JSON.generate(record))

      collector.collect
      expect(JSON.parse(File.read(path))['cells'].first.fetch('traffic')).to be == site['traffic']
      stats = File.join(dir, '_data/compliance/traffic.json')
      nights = JSON.parse(File.read(stats))
      expect(nights.first.values_at('from', 'to')).to be == %w[2026-06-16T08:00:00Z 2026-06-17T08:00:00Z]
      groups = nights.first.fetch('groups')
      expect(groups['all']['tests_run']).to be == nil
      expect(groups['supervisor']['tests_run']).to be == 2
      expect(groups['all'].slice('reports', 'measured')).to be == { 'reports' => 3, 'measured' => 2 }
      expect(groups.dig('site', 'total', 'sent')).to be == { 'count' => 2, 'payload_bytes' => 400 }
      expect(groups.dig('supervisor', 'total', 'received')).to be == { 'count' => 1, 'payload_bytes' => 150 }
      expect(groups.dig('all', 'by_type', 'Version')).to be == {
        'sent' => { 'count' => 3, 'payload_bytes' => 450 }, 'received' => { 'count' => 1, 'payload_bytes' => 150 }
      }
      source.reports = []
      collector.collect
      expect(JSON.parse(File.read(stats))).to be == nights

      legacy['test_outcomes'] = { 'a' => 'passed', 'b' => 'passed', 'c' => 'skipped' }
      source.reports = [site, supervisor, legacy, pr]
      subject.new(github: source, website_dir: dir, data_dir: File.join(dir, 'data'),
                  source_repo: 'example/devices', now: Time.utc(2026, 6, 17, 8), full: true).collect
      all = JSON.parse(File.read(stats)).first.dig('groups', 'all')
      expect(all['tests_run']).to be == 6
      expect(all.dig('total', 'sent', 'count') + all.dig('total', 'received', 'count')).to be == 4
    end
  end
end
