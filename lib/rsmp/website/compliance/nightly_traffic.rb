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

        def intervals(previous:, last_collection:, as_of:)
          # Previously published daily records have no collection boundaries.
          windows = previous.filter_map do |entry|
            [Time.iso8601(entry.fetch('from')), Time.iso8601(entry.fetch('to'))] if entry['from'] && entry['to']
          end
          finish = Time.at(as_of.to_i).utc
          # Preserve short manual collections as candidate cutoffs, even when
          # more than seven of them fall within the last twenty hours.
          cutoffs = Array(previous.first&.fetch('collection_times', [])).map { |time| Time.iso8601(time) }
          cutoffs.concat(windows.flatten).append(last_collection, finish)
          cutoffs = cutoffs.compact.uniq.sort
          start = cutoffs.reverse.find { |time| time <= finish - MINIMUM_SPAN } || finish - 86_400
          windows = ([[start, finish]] + windows.reject { |from, _to| from == start }).first(7)

          totals = windows.to_h { |window| [window, empty_groups] }
          each_scheduled_report do |kind, cell, completed|
            next if completed <= windows.last.first || completed > finish

            tests = cell['test_outcomes']&.count { |_id, outcome| %w[passed failed errored].include?(outcome) }
            totals.each do |(from, to), groups|
              next unless from < completed && completed <= to

              [groups['all'], groups[kind]].each { |group| add_report(group, cell['traffic'], tests) }
            end
          end
          periods = totals.map do |(from, to), groups|
            { 'from' => from.utc.iso8601, 'to' => to.utc.iso8601, 'groups' => groups }
          end
          periods.first['collection_times'] = cutoffs.select { |time| start < time && time <= finish }.map(&:iso8601)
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
