# frozen_string_literal: true

require "json"
require "time"

module Db2Rclone
  # Wraps the rclone binary. The remote is configured entirely through
  # environment variables — every key under `rclone:` in the config
  # becomes RCLONE_CONFIG_BACKUP_<KEY> — so all options from
  # https://rclone.org/overview/ are available and no credentials touch
  # the command line or an rclone.conf file.
  class Rclone
    REMOTE = "backup"

    # rclone exit code for "directory not found":
    # https://rclone.org/docs/#exit-code
    DIRECTORY_NOT_FOUND = 3

    Entry = Struct.new(:key, :time, :size)

    def initialize(config, shell: Shell)
      @config = config
      @shell = shell
    end

    # Variables for the rclone child process. Settings for our remote
    # that are inherited from the parent environment but absent from the
    # config are unset (nil), so they can't silently mix into the remote.
    def env
      prefix = "RCLONE_CONFIG_#{REMOTE.upcase}_"
      inherited = ENV.keys.select { |name| name.start_with?(prefix) }
      configured = @config.rclone.to_h do |key, value|
        ["#{prefix}#{key.to_s.upcase}", value.to_s]
      end

      inherited.to_h { |name| [name, nil] }.merge(configured)
    end

    def remote_path(key = nil)
      base = "#{REMOTE}:#{@config.bucket}"
      base = "#{base}/#{@config.prefix}" unless @config.prefix.empty?
      key ? "#{base}/#{key}" : base
    end

    # --ignore-existing: backup keys carry a second-resolution timestamp,
    # so two backups within the same second would otherwise silently
    # overwrite each other. Keeping the first is safe — two dumps taken
    # in the same second are practically identical.
    def upload(local_path, key)
      run("copyto", "--ignore-existing", local_path, remote_path(key))
    end

    def download(key, local_path)
      run("copyto", remote_path(key), local_path)
    end

    def delete(key)
      run("deletefile", remote_path(key))
    end

    # All backups of *this* backup name on the remote, newest first.
    # Scoping to the configured name means several apps can share a
    # bucket/prefix without list/prune touching each other's backups.
    def entries
      JSON.parse(list_json).filter_map do |item|
        match = filename_pattern.match(item["Name"]) or next

        Entry.new(item["Name"], parse_utc(match[1]), item["Size"])
      end.sort_by(&:time).reverse
    end

    private

    def filename_pattern
      /\A#{Regexp.escape(@config.name)}-(\d{8}T\d{6})\.sql\.gz\z/
    end

    # Filenames carry UTC timestamps; parse them as such so Entry#time
    # is a correct instant regardless of the server's local timezone.
    def parse_utc(timestamp)
      Time.strptime("#{timestamp}+00:00", "%Y%m%dT%H%M%S%z")
    end

    def list_json
      capture("lsjson", "--files-only", remote_path)
    rescue CommandFailed => e
      # The remote directory doesn't exist before the first backup.
      e.exitstatus == DIRECTORY_NOT_FOUND ? "[]" : raise
    end

    # The remote is defined only by our environment variables. Pointing
    # rclone at a config file named "notfound" keeps an existing
    # rclone.conf (which may define its own [backup] remote) out of the
    # picture: rclone >= 1.55 treats that name as an in-memory config,
    # older versions just find no file and use defaults.
    NO_CONFIG_FILE = ["--config", "/notfound"].freeze

    def run(*args)
      ensure_available!
      @shell.execute(env, ["rclone", *NO_CONFIG_FILE, *args])
    end

    def capture(*args)
      ensure_available!
      @shell.capture(env, ["rclone", *NO_CONFIG_FILE, *args])
    end

    def ensure_available!
      @shell.available?("rclone") or
        raise Error, "rclone not found on PATH — install it from https://rclone.org"
    end
  end
end
