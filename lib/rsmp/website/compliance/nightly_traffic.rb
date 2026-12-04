# frozen_string_literal: true

require 'time'
require 'tzinfo'

module RSMP
  module Website
    module Compliance
      # Statistics for the last seven scheduled nights, grouped by the tested peer.
      class NightlyTraffic
        ZONE = TZInfo::Timezone.get('Europe/Copenhagen')
        DIRECTIONS = %w[sent received].freeze

        def initialize(targets, runs_by_target)
          @targets = targets
          @runs_by_target = runs_by_target
        end

        def nights
          by_date = Hash.new { |hash, date| hash[date] = [] }
          @targets.each do |target|
            kind = target['kind']
            next unless %w[site supervisor].include?(kind)

            @runs_by_target.fetch(target.fetch('id'), []).each do |run|
              next unless run['event'] == 'schedule' && run['started_at']

              date = ZONE.to_local(Time.iso8601(run['started_at'])).to_date.iso8601
              by_date[date] << [kind, run]
            end
          end
          by_date.keys.sort.reverse.first(7).map do |date|
            { 'date' => date, 'groups' => summarize(by_date.fetch(date)) }
          end
        end

        private

        def summarize(runs)
          groups = %w[all site supervisor].to_h do |kind|
            [kind, { 'reports' => 0, 'measured' => 0, 'tests_run' => 0, 'by_type' => {}, 'total' => {} }]
          end
          runs.each do |kind, run|
            run.fetch('cells').each do |cell|
              next if cell['status'] == 'missing'

              tests_run = cell['test_outcomes']&.count { |_id, outcome| %w[passed failed errored].include?(outcome) }
              [groups['all'], groups[kind]].each { |group| add_report(group, cell['traffic'], tests_run) }
            end
          end
          groups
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
