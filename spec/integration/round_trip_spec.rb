# frozen_string_literal: true

require "shellwords"
require "stringio"
require "tmpdir"

# End-to-end smoke test: runs a real dump through the real rclone binary
# into a local rclone remote, then mutates the database and restores.
#
# Excluded from the default spec run. Requires a running database and
# the rclone + client binaries. Enable with:
#
#   DB2RCLONE_INTEGRATION=1 DB2RCLONE_TEST_ADAPTER=mysql2 \
#     DB2RCLONE_TEST_USERNAME=tester DB2RCLONE_TEST_PASSWORD=password \
#     bundle exec rspec --tag integration
#
# Connection settings (all optional except adapter and username):
#   DB2RCLONE_TEST_ADAPTER   mysql2 | postgresql
#   DB2RCLONE_TEST_HOST      default 127.0.0.1
#   DB2RCLONE_TEST_PORT      default 3306 / 5432
#   DB2RCLONE_TEST_USERNAME
#   DB2RCLONE_TEST_PASSWORD  default ""
#   DB2RCLONE_TEST_DATABASE  default db2rclone_test
RSpec.describe "Backup round trip", :integration do
  let(:adapter) { ENV.fetch("DB2RCLONE_TEST_ADAPTER") }
  let(:database) do
    {
      "adapter" => adapter,
      "host" => ENV.fetch("DB2RCLONE_TEST_HOST", "127.0.0.1"),
      "port" => Integer(ENV.fetch("DB2RCLONE_TEST_PORT", default_port)),
      "username" => ENV.fetch("DB2RCLONE_TEST_USERNAME"),
      "password" => ENV.fetch("DB2RCLONE_TEST_PASSWORD", ""),
      "database" => ENV.fetch("DB2RCLONE_TEST_DATABASE", "db2rclone_test"),
    }
  end

  let(:config) do
    Db2Rclone::Config.new(
      {
        "bucket" => bucket,
        "name" => "smoke",
        "rclone" => { "type" => "local" },
        "retention" => { "keep_daily" => 1, "keep_weekly" => 0 },
      },
      app_database: database,
    )
  end
  let(:runner) { Db2Rclone::Runner.new(config, out: StringIO.new) }

  attr_reader :bucket

  around do |example|
    Dir.mktmpdir("db2rclone-smoke") do |dir|
      @bucket = dir
      example.run
    end
  end

  before do
    sql("DROP TABLE IF EXISTS widgets;")
    # Older MariaDB servers default to latin1, which can't hold emoji.
    charset = mysql? ? " DEFAULT CHARSET=utf8mb4" : ""
    sql("CREATE TABLE widgets (id integer PRIMARY KEY, name varchar(50))" \
        "#{charset};")
    # A 4-byte character: lost by dumps in MySQL's utf8mb3.
    sql("INSERT INTO widgets (id, name) VALUES (1, 'original 🍎');")
  end

  it "backs up, restores over changed data, and prunes by retention" do
    old_backup = runner.backup(time: Time.utc(2020, 1, 1, 3, 0, 0))
    current = runner.backup

    expect(File).to exist(File.join(bucket, old_backup))
    expect(File).to exist(File.join(bucket, current))
    expect(File.size(File.join(bucket, current))).to be > 0

    # Damage the data, then restore the backup over it.
    sql("UPDATE widgets SET name = 'changed' WHERE id = 1;")
    sql("INSERT INTO widgets (id, name) VALUES (2, 'extra');")

    runner.restore(current)

    expect(sql("SELECT name FROM widgets WHERE id = 1;")).to eq "original 🍎"
    expect(sql("SELECT count(*) FROM widgets;")).to eq "1"

    # keep_daily: 1 keeps only the newest day; the 2020 backup goes.
    pruned = runner.prune

    expect(pruned.map(&:key)).to eq [old_backup]
    expect(File).not_to exist(File.join(bucket, old_backup))
    expect(File).to exist(File.join(bucket, current))
  end

  it "restores the latest backup" do
    runner.backup(time: Time.utc(2020, 1, 1, 3, 0, 0))
    sql("UPDATE widgets SET name = 'newer' WHERE id = 1;")
    runner.backup

    sql("UPDATE widgets SET name = 'changed' WHERE id = 1;")
    runner.restore("latest")

    expect(sql("SELECT name FROM widgets WHERE id = 1;")).to eq "newer"
  end

  it "restores a db2fog backup into a database without the tables" do
    key = "dump-#{database["database"]}-202611300400.sql.gz"
    db2fog_dump(File.join(bucket, key))
    sql("DROP TABLE widgets;")

    runner.restore(key)

    expect(sql("SELECT name FROM widgets WHERE id = 1;")).to eq "original 🍎"
  end

  it "refuses to restore a corrupt backup without touching the database" do
    key = runner.backup
    path = File.join(bucket, key)
    File.binwrite(path, File.binread(path)[0, File.size(path) / 2])

    sql("UPDATE widgets SET name = 'live' WHERE id = 1;")

    expect { runner.restore(key) }
      .to raise_error(Db2Rclone::Error, /corrupt/)
    expect(sql("SELECT name FROM widgets WHERE id = 1;")).to eq "live"
  end

  def mysql? = adapter.match?(/mysql|trilogy|mariadb/)

  # Writes a dump exactly the way db2fog made them.
  def db2fog_dump(path)
    if mysql?
      Db2Rclone::Shell.pipe(
        { "MYSQL_PWD" => database["password"] },
        ["mysqldump", "--quick", "--single-transaction", "--create-options",
         "--default-character-set=utf8mb4", *column_statistics_off,
         "-u", database["username"], "-h", database["host"],
         "-P", database["port"].to_s, database["database"]].shelljoin,
        "gzip -9 > #{path.shellescape}",
      )
    else
      Db2Rclone::Shell.run(
        { "PGPASSWORD" => database["password"] },
        ["pg_dump", "--clean", "--format=p", "--compress=9",
         "-U", database["username"], "-h", database["host"],
         "-p", database["port"].to_s, "-w", database["database"]].shelljoin +
        " > #{path.shellescape}",
      )
    end
  end

  # Oracle's mysqldump 8 fails against MariaDB unless told not to dump
  # histograms (see Handlers::MySQL#compatibility_options).
  def column_statistics_off
    help = Db2Rclone::Shell.capture({}, ["mysqldump", "--no-defaults", "--help"])
    help.include?("column-statistics") ? ["--column-statistics=0"] : []
  end

  def default_port
    adapter.match?(/mysql|trilogy|mariadb/) ? 3306 : 5432
  end

  def sql(query)
    output =
      if mysql?
        Db2Rclone::Shell.capture(
          { "MYSQL_PWD" => database["password"] },
          ["mysql", "--default-character-set=utf8mb4",
           "--host", database["host"],
           "--port", database["port"].to_s,
           "--user", database["username"],
           "--batch", "--skip-column-names",
           database["database"], "-e", query],
        )
      else
        Db2Rclone::Shell.capture(
          { "PGPASSWORD" => database["password"],
            "PGCLIENTENCODING" => "UTF8" },
          ["psql", "-h", database["host"], "-p", database["port"].to_s,
           "-U", database["username"], "-d", database["database"],
           "--tuples-only", "--no-align", "--quiet", "-c", query],
        )
      end

    output.force_encoding(Encoding::UTF_8).strip
  end
end
