# frozen_string_literal: true

require "date"

module Db2Rclone
  # Retention policy: keep the `keep_last` newest backups, the newest
  # backup of each calendar day for `keep_daily` days and the newest
  # backup of each ISO week for `keep_weekly` weeks; everything else is
  # prunable.
  class Retention
    def self.from(config)
      new(
        keep_last: config.retention.fetch("keep_last", 0),
        keep_daily: config.retention.fetch("keep_daily", 7),
        keep_weekly: config.retention.fetch("keep_weekly", 4),
      )
    end

    def initialize(keep_last: 0, keep_daily: 7, keep_weekly: 4)
      @keep_last = validate(:keep_last, keep_last)
      @keep_daily = validate(:keep_daily, keep_daily)
      @keep_weekly = validate(:keep_weekly, keep_weekly)

      if [@keep_last, @keep_daily, @keep_weekly].all?(&:zero?)
        raise Error, "retention would keep no backups at all " \
                     "(keep_last, keep_daily and keep_weekly are all 0); " \
                     "refusing a policy that prunes everything"
      end
    end

    def prunable(entries)
      entries - keep(entries)
    end

    private

    # A YAML value like `keep_daily: ~` arrives as nil and would crash
    # deep inside prune; fail early with a clear message instead.
    def validate(setting, value)
      unless value.is_a?(Integer) && value >= 0
        raise Error, "retention #{setting} must be a non-negative " \
                     "integer, got #{value.inspect}"
      end

      value
    end

    def keep(entries)
      (entries.max_by(@keep_last, &:time) +
       newest_per(entries, @keep_daily) { |date| date } +
       newest_per(entries, @keep_weekly) { |date| [date.cwyear, date.cweek] })
        .uniq
    end

    def newest_per(entries, count, &group)
      entries.group_by { |entry| group.call(entry.time.to_date) }
             .sort.reverse
             .first(count)
             .map { |_, group_entries| group_entries.max_by(&:time) }
    end
  end
end
