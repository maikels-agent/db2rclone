# frozen_string_literal: true

require "tmpdir"
require "shellwords"

module Db2Rclone
  # High-level operations used by the rake tasks (and usable directly
  # from any Ruby code).
  class Runner
    def initialize(config, rclone: nil, handler: nil, retention: nil,
                   shell: Shell, out: $stdout)
      @config = config
      @rclone = rclone || Rclone.new(config)
      @handler = handler || Handlers.for(config.database, config.dump_options)
      @retention = retention || Retention.from(config)
      @shell = shell
      @out = out
    end

    # Builds a runner from a Rails app's database.yml and
    # config/db2rclone.yml. Backups are named "<app>-<env>-<timestamp>".
    #
    # Note: only the primary database is backed up. If you run a
    # multi-database app and need the others too, contributions are
    # welcome: https://github.com/openfoodfoundation/db2rclone
    def self.for_rails
      db = ActiveRecord::Base.connection_db_config.configuration_hash
      app = Rails.application.class.module_parent_name.underscore

      config = Config.load(
        path: Rails.root.join("config", "db2rclone.yml"),
        env: Rails.env,
        database: {
          "adapter" => db[:adapter],
          "host" => db[:host],
          "port" => db[:port],
          "socket" => db[:socket],
          "username" => db[:username],
          "password" => db[:password],
          "database" => db[:database],
          "name" => "#{app}-#{Rails.env}",
        },
      )

      new(config)
    end

    def backup(time: Time.now.utc)
      filename = "#{name}-#{time.strftime("%Y%m%dT%H%M%S")}.sql.gz"

      Dir.mktmpdir do |dir|
        local = File.join(dir, filename)
        log "Dumping #{@config.database.fetch("database")} ..."
        @handler.dump(local)

        log "Uploading #{filename} (#{size_mb(local)} MB) " \
            "to #{@rclone.remote_path} ..."
        @rclone.upload(local, filename)
      end

      log "Done."
      filename
    end

    def list
      @rclone.entries.each do |entry|
        log format("%-60s %8.1f MB  %s",
                   entry.key,
                   entry.size / 1024.0 / 1024.0,
                   entry.time.strftime("%Y-%m-%d %H:%M UTC"))
      end
    end

    def prune(dry_run: false)
      doomed = @retention.prunable(@rclone.entries)

      if doomed.empty?
        log "Nothing to prune."
      else
        doomed.each do |entry|
          if dry_run
            log "Would delete #{entry.key} (dry run)"
          else
            log "Deleting #{entry.key}"
            @rclone.delete(entry.key)
          end
        end
      end

      doomed
    end

    # Downloads the backup to a local file and verifies its integrity
    # before a single statement reaches the database. Restores used to
    # stream straight from remote storage, but a network failure halfway
    # through would leave a MySQL database partially restored — the
    # dump's DROP statements have no transaction to roll back.
    def restore(key)
      unless key.to_s.match?(%r{\A[^/\\]+\.sql\.gz\z})
        raise Error, "Invalid backup key #{key.inspect} — expected a " \
                     "filename like name-YYYYMMDDTHHMMSS.sql.gz " \
                     "(see rake db2rclone:list)"
      end

      Dir.mktmpdir do |dir|
        local = File.join(dir, key)
        log "Downloading #{key} ..."
        @rclone.download(key, local)

        log "Verifying #{key} ..."
        verify_gzip!(local)

        log "Restoring #{key} into #{@config.database.fetch("database")} ..."
        @handler.restore(local)
      end
      log "Done."
    end

    def database_name
      @config.database.fetch("database")
    end

    private

    def verify_gzip!(path)
      @shell.execute({}, ["gzip", "-t", path])
    rescue CommandFailed
      raise Error, "Backup #{File.basename(path)} is corrupt " \
                   "(gzip integrity check failed); the database was " \
                   "not touched"
    end

    def name
      @config.name
    end

    def size_mb(path)
      (File.size(path) / 1024.0 / 1024.0).round(1)
    end

    def log(message)
      @out.puts(message)
    end
  end
end
