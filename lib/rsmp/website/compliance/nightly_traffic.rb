# frozen_string_literal: true

require 'time'

module RSMP
  module Website
    module Compliance
      # Statistics for the last seven collection intervals, grouped by the tested peer.
      class NightlyTraffic
        MINIMUM_SPAN = 20 * 60 * 60
        DIRECTIONS = %w[sent received].freeze

        def initialize(targets, runs_by_target)
          @targets = targets
          @runs_by_target = runs_by_target
        end

        def intervals(previous:, last_collection:, as_of:, rebuild_since: nil)
          # Previously published daily records have no collection boundaries.
          published = {}
          previous.each do |entry|
            next unless entry['from'] && entry['to']

            published[[Time.iso8601(entry['from']), Time.iso8601(entry['to'])]] = entry.fetch('groups')
          end
          finish = Time.at(as_of.to_i).utc
          # Preserve short manual collections as candidate cutoffs, even when
          # more than seven of them fall within the last twenty hours.
          cutoffs = Array(previous.first&.fetch('collection_times', [])).map { |time| Time.iso8601(time) }
          cutoffs.concat(published.keys.map(&:last)).append(last_collection, finish)
          cutoffs = cutoffs.compact.uniq.sort
          start = cutoffs.reverse.find { |time| time <= finish - MINIMUM_SPAN } || finish - 86_400
          # A full rebuild can only compute totals for the reports it requested.
          from = [start, rebuild_since].compact.max
          windows = ([[from, finish]] + published.keys.reject { |old_from, _to| old_from == from }).first(7)

          covered = windows.select { |window_start, _to| !rebuild_since || window_start >= rebuild_since }
          totals = covered.to_h { |window| [window, empty_groups] }
          earliest = covered.map(&:first).min
          each_scheduled_report do |kind, cell, completed|
            next if completed <= earliest || completed > finish

            tests = cell['test_outcomes']&.count { |_id, outcome| %w[passed failed errored].include?(outcome) }
            totals.each do |(from, to), groups|
              next unless from < completed && completed <= to

              [groups['all'], groups[kind]].each { |group| add_report(group, cell['traffic'], tests) }
            end
          end
          periods = windows.map do |window|
            window_start, window_end = window
            groups = totals.fetch(window) { published.fetch(window) }
            { 'from' => window_start.utc.iso8601, 'to' => window_end.utc.iso8601, 'groups' => groups }
          end
          periods.first['collection_times'] = cutoffs.select { |time| start <= time && time <= finish }.map(&:iso8601)
          periods
        end

        private

        def each_scheduled_report
          @targets.each do |target|
            kind = target['kind']
            next unless %w[site supervisor].include?(kind)

            @runs_by_target.fetch(target.fetch('id'), []).each do |run|
              next unless run['event'] == 'schedule'

              run.fetch('cells').each do |cell|
                next if cell['status'] == 'missing'

                timestamp = cell['completed_at'] || run['completed_at']
                yield kind, cell, Time.iso8601(timestamp) if timestamp
              end
            end
          end
        end

        def empty_groups
          %w[all site supervisor].to_h do |kind|
            [kind, { 'reports' => 0, 'measured' => 0, 'tests_run' => 0, 'by_type' => {}, 'total' => {} }]
          end
        end

        def add_report(group, traffic, tests_run)
          group['reports'] += 1
          previous = group['tests_run']
          group['tests_run'] = previous && tests_run && previous + tests_run
          return unless traffic

          group['measured'] += 1
          DIRECTIONS.each do |direction|
            traffic.fetch(direction).fetch('by_type').each do |type, stats|
              row = group['by_type'][type] ||= {}
              [row, group['total']].each do |totals|
                values = totals[direction] ||= { 'count' => 0, 'payload_bytes' => 0 }
                values['count'] += stats.fetch('count')
                values['payload_bytes'] += stats.fetch('payload_bytes')
              end
            end
          end
        end
      end
    end
  end
end
