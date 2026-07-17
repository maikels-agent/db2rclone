# frozen_string_literal: true

require "shellwords"
require "tempfile"

module Db2Rclone
  module Handlers
    # Dumps and restores MySQL/MariaDB databases. Credentials are passed
    # via a temporary defaults file so the password never appears in the
    # process list.
    #
    # Note: triggers are included by mysqldump by default. Add
    # "--routines" (stored procedures/functions) or "--events" (scheduled
    # events) to dump_options only if your app uses them — both require
    # extra privileges for the backup user.
    class MySQL
      DEFAULT_OPTIONS = ["--single-transaction", "--quick"].freeze

      # On an SQL error the mysql client echoes the entire failing
      # statement to stderr — potentially megabytes of row data. Keep
      # only the tail, which carries the actual "ERROR ..." line.
      # tail consumes all input, so mysql never dies from SIGPIPE.
      STDERR_TAIL_BYTES = 2048

      def initialize(database, dump_options = nil, shell: Shell)
        @db = database
        @options = dump_options || DEFAULT_OPTIONS
        @shell = shell
      end

      def dump(target)
        with_defaults_file do |cnf|
          @shell.pipe({},
                      [dump_command, "--defaults-extra-file=#{cnf}",
                       *@options, *compatibility_options,
                       @db.fetch("database")].shelljoin,
                      "gzip > #{target.shellescape}")
        end
      end

      # Restores a local, already verified backup file.
      #
      # MySQL restores are NOT transactional: a failure mid-import leaves
      # the database partially restored. Restoring from a verified local
      # file (instead of streaming from the network) removes the most
      # likely cause of such a failure.
      def restore(path)
        with_defaults_file do |cnf|
          @shell.pipe({},
                      "gunzip -c #{path.shellescape}",
                      ["mysql", "--defaults-extra-file=#{cnf}",
                       @db.fetch("database")].shelljoin +
                      " 2> >(tail -c #{STDERR_TAIL_BYTES} >&2)")
        end
      end

      private

      def dump_command
        @db["dump_command"] ||
          (@shell.available?("mariadb-dump") ? "mariadb-dump" : "mysqldump")
      end

      # Oracle's mysqldump 8+ dumps optimizer histograms by querying
      # information_schema.COLUMN_STATISTICS — a table that only exists
      # in MySQL 8. Run against a MariaDB server, that query fails and
      # aborts the whole dump ("Unknown table 'COLUMN_STATISTICS'").
      # Histograms are derived data (regenerable with ANALYZE TABLE),
      # so we disable them whenever the client understands the option.
      # MariaDB's clients don't have it and would reject it as an
      # unknown option, hence the capability check instead of a plain
      # default.
      def compatibility_options
        return [] if @options.any? { |o| o.start_with?("--column-statistics") }
        return [] unless supports_column_statistics?

        ["--column-statistics=0"]
      end

      def supports_column_statistics?
        @shell.capture({}, [dump_command, "--no-defaults", "--help"])
              .include?("column-statistics")
      rescue CommandFailed
        false
      end

      def with_defaults_file(&block)
        Tempfile.create(["db2rclone", ".cnf"]) do |file|
          file.write("[client]\n")
          # With neither host nor socket, the client uses its default
          # Unix socket. host/port select TCP; socket selects a path.
          if socket?
            file.write("socket=#{cnf_value(@db["socket"])}\n")
          elsif host?
            file.write("host=#{cnf_value(@db["host"])}\n")
            file.write("port=#{Integer(@db["port"] || 3306)}\n")
          end
          file.write("user=#{cnf_value(@db["username"])}\n")
          file.write("password=#{cnf_value(@db["password"])}\n")
          file.flush
          block.call(file.path)
        end
      end

      def host? = !@db["host"].to_s.empty?
      def socket? = !@db["socket"].to_s.empty?

      # Quote a value for a MySQL option file. The option-file parser
      # processes backslash escapes (\t, \n, \\, ...) inside quoted
      # values, so backslashes and double quotes must be escaped or
      # credentials containing them would be silently corrupted.
      def cnf_value(value)
        value = value.to_s
        if value.match?(/[\r\n]/)
          raise Error, "MySQL connection settings must not contain line breaks"
        end

        %("#{value.gsub(/[\\"]/) { |char| "\\#{char}" }}")
      end
    end
  end
end
