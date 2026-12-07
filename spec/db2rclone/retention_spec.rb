# frozen_string_literal: true

RSpec.describe Db2Rclone::Retention do
  def entry(time_string)
    Db2Rclone::Rclone::Entry.new("app-#{time_string}.sql.gz",
                                 Time.strptime(time_string, "%Y%m%dT%H%M%S"),
                                 100)
  end

  it "keeps the newest backup of each day within the daily window" do
    retention = described_class.new(keep_daily: 2, keep_weekly: 0)
    morning = entry("20260714T030000")
    evening = entry("20260714T220000")
    yesterday = entry("20260713T030000")
    old = entry("20260601T030000")

    prunable = retention.prunable([evening, morning, yesterday, old])

    expect(prunable).to contain_exactly(morning, old)
  end

  it "keeps the newest backup of each ISO week within the weekly window" do
    retention = described_class.new(keep_daily: 0, keep_weekly: 2)
    this_week_a = entry("20260713T030000") # Monday
    this_week_b = entry("20260715T030000") # Wednesday, same ISO week
    last_week = entry("20260708T030000")
    ancient = entry("20260501T030000")

    prunable = retention.prunable([this_week_b, this_week_a, last_week, ancient])

    expect(prunable).to contain_exactly(this_week_a, ancient)
  end

  it "combines daily and weekly retention" do
    retention = described_class.new(keep_daily: 1, keep_weekly: 1)
    today = entry("20260715T030000")
    yesterday = entry("20260714T030000")

    # Today's backup is kept both as newest daily and newest weekly;
    # yesterday's is covered by neither window.
    expect(retention.prunable([today, yesterday]))
      .to contain_exactly(yesterday)
  end

  it "keeps the keep_last newest backups regardless of day" do
    retention = described_class.new(keep_last: 3, keep_daily: 1,
                                    keep_weekly: 0)
    backups = %w[20260715T200000 20260715T160000 20260715T120000
                 20260715T080000 20260714T200000].map { |t| entry(t) }

    expect(retention.prunable(backups)).to eq backups.last(2)
  end

  it "handles the ISO week/year boundary correctly" do
    retention = described_class.new(keep_daily: 0, keep_weekly: 2)
    # 2027-01-01 falls in ISO week 53 of ISO year 2026.
    new_year = entry("20270101T030000")
    december = entry("20261220T030000")

    expect(retention.prunable([new_year, december])).to be_empty
  end

  it "prunes nothing when there are no entries" do
    expect(described_class.new.prunable([])).to eq []
  end

  describe "validation" do
    it "rejects nil retention values (YAML `keep_daily: ~`)" do
      expect { described_class.new(keep_daily: nil) }
        .to raise_error(Db2Rclone::Error, /keep_daily must be a non-negative/)
    end

    it "rejects non-integer and negative retention values" do
      expect { described_class.new(keep_weekly: "4") }
        .to raise_error(Db2Rclone::Error, /keep_weekly/)
      expect { described_class.new(keep_daily: -1) }
        .to raise_error(Db2Rclone::Error, /keep_daily/)
    end

    it "refuses a policy that would keep no backups at all" do
      expect { described_class.new(keep_daily: 0, keep_weekly: 0) }
        .to raise_error(Db2Rclone::Error, /keep no backups/)
    end

    it "accepts keep_last alone" do
      expect(described_class.new(keep_last: 1, keep_daily: 0, keep_weekly: 0)
               .prunable([])).to eq []
    end

    it "validates keep_last" do
      expect { described_class.new(keep_last: nil) }
        .to raise_error(Db2Rclone::Error, /keep_last/)
    end
  end

  describe ".from" do
    it "reads keep_last from the config" do
      config = Db2Rclone::Config.new(
        { "retention" => { "keep_last" => 2, "keep_daily" => 0,
                           "keep_weekly" => 0 } },
      )
      a, b, c = %w[20260715T030000 20260714T030000 20260713T030000]
                .map { |t| entry(t) }

      expect(described_class.from(config).prunable([a, b, c])).to eq [c]
    end

    it "reads keep_daily and keep_weekly from the config" do
      config = Db2Rclone::Config.new(
        { "retention" => { "keep_daily" => 1, "keep_weekly" => 0 } },
      )
      retention = described_class.from(config)
      today = entry("20260715T030000")
      yesterday = entry("20260714T030000")

      expect(retention.prunable([today, yesterday]))
        .to contain_exactly(yesterday)
    end
  end
end
