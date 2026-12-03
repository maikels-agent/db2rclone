# frozen_string_literal: true

RSpec.describe Db2Rclone::Rclone do
  let(:shell) { FakeShell.new }
  let(:config) do
    Db2Rclone::Config.new({
      "bucket" => "backups",
      "prefix" => "db",
      "name" => "app",
      "rclone" => {
        "type" => "swift",
        "user" => "maikel",
        "key" => "secret",
        "env_auth" => false,
      },
    })
  end
  subject(:rclone) { described_class.new(config, shell: shell) }

  describe "#env" do
    it "maps every config key verbatim to an RCLONE_CONFIG env variable" do
      expect(rclone.env).to eq(
        "RCLONE_CONFIG_BACKUP_TYPE" => "swift",
        "RCLONE_CONFIG_BACKUP_USER" => "maikel",
        "RCLONE_CONFIG_BACKUP_KEY" => "secret",
        "RCLONE_CONFIG_BACKUP_ENV_AUTH" => "false",
      )
    end
  end

  describe "#env isolation" do
    around do |example|
      ENV["RCLONE_CONFIG_BACKUP_ENDPOINT"] = "https://stray.example.com"
      example.run
    ensure
      ENV.delete("RCLONE_CONFIG_BACKUP_ENDPOINT")
    end

    it "unsets settings for our remote inherited from the parent " \
       "environment, so they can't mix into the configured remote" do
      expect(rclone.env).to include("RCLONE_CONFIG_BACKUP_ENDPOINT" => nil)
      expect(rclone.env).to include("RCLONE_CONFIG_BACKUP_TYPE" => "swift")
    end

    it "lets the config override an inherited setting" do
      config = Db2Rclone::Config.new({
        "bucket" => "b",
        "rclone" => { "endpoint" => "https://ours.example.com" },
      })

      expect(described_class.new(config, shell: shell).env)
        .to eq("RCLONE_CONFIG_BACKUP_ENDPOINT" => "https://ours.example.com")
    end
  end

  it "never reads an rclone.conf, which could define its own [backup] " \
     "remote" do
    rclone.delete("a.sql.gz")
    rclone.entries

    [*shell.executes, *shell.captures].each do |call|
      expect(call.stages.take(3)).to eq ["rclone", "--config", "/notfound"]
    end
  end

  describe "#remote_path" do
    it "includes bucket and prefix" do
      expect(rclone.remote_path).to eq "backup:backups/db"
      expect(rclone.remote_path("a.sql.gz")).to eq "backup:backups/db/a.sql.gz"
    end

    it "omits an empty prefix" do
      config = Db2Rclone::Config.new({ "bucket" => "backups", "rclone" => {} })

      expect(described_class.new(config, shell: shell).remote_path)
        .to eq "backup:backups"
    end
  end

  describe "#upload" do
    it "runs rclone copyto with the configured environment, no shell, " \
       "never overwriting an existing backup of the same second" do
      rclone.upload("/tmp/a.sql.gz", "a.sql.gz")

      call = shell.executes.last
      expect(call.stages)
        .to eq ["rclone", "--config", "/notfound", "copyto", "--ignore-existing",
                "/tmp/a.sql.gz", "backup:backups/db/a.sql.gz"]
      expect(call.env).to include("RCLONE_CONFIG_BACKUP_TYPE" => "swift")
    end
  end

  describe "#download" do
    it "runs rclone copyto from the remote to the local path" do
      rclone.download("a.sql.gz", "/tmp/a.sql.gz")

      call = shell.executes.last
      expect(call.stages)
        .to eq ["rclone", "--config", "/notfound", "copyto", "backup:backups/db/a.sql.gz",
                "/tmp/a.sql.gz"]
      expect(call.env).to include("RCLONE_CONFIG_BACKUP_TYPE" => "swift")
    end
  end

  describe "#delete" do
    it "runs rclone deletefile" do
      rclone.delete("a.sql.gz")

      expect(shell.executes.last.stages)
        .to eq ["rclone", "--config", "/notfound", "deletefile", "backup:backups/db/a.sql.gz"]
    end
  end

  describe "#entries" do
    it "parses lsjson output into entries, newest first" do
      shell.capture_output = <<~JSON
        [
          {"Name": "app-20260101T010000.sql.gz", "Size": 100},
          {"Name": "app-20260301T010000.sql.gz", "Size": 300},
          {"Name": "unrelated-file.txt", "Size": 1},
          {"Name": "app-20260201T010000.sql.gz", "Size": 200}
        ]
      JSON

      entries = rclone.entries

      expect(shell.captures.last.stages)
        .to eq ["rclone", "--config", "/notfound", "lsjson", "--files-only", "backup:backups/db"]
      expect(entries.map(&:key)).to eq [
        "app-20260301T010000.sql.gz",
        "app-20260201T010000.sql.gz",
        "app-20260101T010000.sql.gz",
      ]
      expect(entries.first.size).to eq 300
    end

    it "parses filename timestamps as UTC instants" do
      shell.capture_output =
        '[{"Name": "app-20260301T010000.sql.gz", "Size": 300}]'

      time = rclone.entries.first.time

      expect(time).to eq Time.utc(2026, 3, 1, 1, 0, 0)
      expect(time.utc_offset).to eq 0
    end

    it "ignores backups of other apps sharing the same bucket/prefix" do
      shell.capture_output = <<~JSON
        [
          {"Name": "app-20260301T010000.sql.gz", "Size": 300},
          {"Name": "otherapp-20260301T020000.sql.gz", "Size": 300},
          {"Name": "app-staging-20260301T030000.sql.gz", "Size": 300}
        ]
      JSON

      expect(rclone.entries.map(&:key))
        .to eq ["app-20260301T010000.sql.gz"]
    end

    it "returns no entries when the remote path does not exist yet" do
      shell.capture_exitstatus = 3 # rclone: directory not found

      expect(rclone.entries).to eq []
    end

    it "re-raises other rclone failures" do
      shell.capture_exitstatus = 1

      expect { rclone.entries }
        .to raise_error(Db2Rclone::CommandFailed, /Command failed/)
    end
  end

  it "raises a helpful error when rclone is not installed" do
    shell.available_binaries = []

    expect { rclone.delete("a.sql.gz") }
      .to raise_error(Db2Rclone::Error, /rclone not found/)
  end
end
