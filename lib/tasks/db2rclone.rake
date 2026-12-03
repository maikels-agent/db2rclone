# frozen_string_literal: true

namespace :db2rclone do
  desc "Dump the database and upload it to the configured storage"
  task backup: :environment do
    Db2Rclone::Runner.for_rails.backup
  end

  desc "List remote backups"
  task list: :environment do
    Db2Rclone::Runner.for_rails.list
  end

  desc "Delete remote backups outside the retention policy " \
       "(DRY_RUN=1 to preview)"
  task prune: :environment do
    dry_run = %w[1 true yes].include?(ENV["DRY_RUN"].to_s.downcase)
    Db2Rclone::Runner.for_rails.prune(dry_run: dry_run)
  end

  desc "Restore a backup by key, or the newest with key \"latest\" " \
       "(rake db2rclone:restore[key] CONFIRM=yes)"
  task :restore, [:key] => :environment do |_, args|
    key = args[:key] or
      abort "Usage: rake db2rclone:restore[filename.sql.gz] " \
            "or rake db2rclone:restore[latest]"
    runner = Db2Rclone::Runner.for_rails

    unless ENV["CONFIRM"] == "yes"
      abort "This will OVERWRITE #{runner.database_name}. " \
            "Re-run with CONFIRM=yes to proceed."
    end

    runner.restore(key)
  end
end
