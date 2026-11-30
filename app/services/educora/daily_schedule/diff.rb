module Educora
  module DailySchedule
    # Diferença entre a grade já avisada (snapshot) e a grade atual.
    class Diff
      FIELDS = %w[start_time end_time discipline classroom room unity].freeze

      attr_reader :added, :removed, :changed, :to_substitute

      def initialize(before_snapshot, after_snapshot)
        before = index(before_snapshot && before_snapshot['lessons'])
        after = index(after_snapshot && after_snapshot['lessons'])
        after_removed = (after_snapshot && after_snapshot['removed'] || []).map { |l| l['weekday_id'] }

        @added = (after.keys - before.keys).map { |k| after[k] }
        @removed = (before.keys - after.keys).map { |k| before[k] }
        @changed = (before.keys & after.keys).map { |k| [before[k], after[k]] }
                                             .reject { |b, a| FIELDS.all? { |f| b[f] == a[f] } }
        @to_substitute = after_removed
      end

      def empty?
        added.empty? && removed.empty? && changed.empty?
      end

      private

      def index(lessons)
        (lessons || []).index_by { |l| l['weekday_id'] }
      end
    end
  end
end
