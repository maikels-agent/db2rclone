# frozen_string_literal: true

require "db2rclone/version"
require "db2rclone/shell"
require "db2rclone/config"
require "db2rclone/rclone"
require "db2rclone/retention"
require "db2rclone/handlers"
require "db2rclone/runner"
require "db2rclone/railtie" if defined?(Rails::Railtie)

# Db2Rclone dumps your database (MySQL/MariaDB or PostgreSQL) and ships
# the compressed dump to any rclone-supported storage backend.
module Db2Rclone
  class Error < StandardError; end

  # Raised when an external command exits with a non-zero status.
  class CommandFailed < Error
    attr_reader :exitstatus

    def initialize(message, exitstatus: nil)
      super(message)
      @exitstatus = exitstatus
    end
  end
end
