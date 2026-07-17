# frozen_string_literal: true

require "db2rclone/handlers/mysql"
require "db2rclone/handlers/postgres"

module Db2Rclone
  module Handlers
    # Picks a handler based on the (ActiveRecord) adapter name.
    def self.for(database, dump_options = nil, shell: Shell)
      case database["adapter"].to_s
      when /mysql|trilogy|mariadb/
        MySQL.new(database, dump_options, shell: shell)
      when /postgres|postgis/
        Postgres.new(database, dump_options, shell: shell)
      else
        raise Error,
              "No handler for adapter #{database["adapter"].inspect} " \
              "(supported: mysql2, trilogy, postgresql, postgis)"
      end
    end
  end
end
