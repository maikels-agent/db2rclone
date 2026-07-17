# frozen_string_literal: true

module Db2Rclone
  # Thin wrapper around shell execution. Everything that touches the
  # system goes through here, which keeps the rest of the gem free of
  # side effects and easy to test.
  module Shell
    module_function

    # Run `stages` as a shell pipeline that fails if any stage fails.
    def pipe(env, *stages)
      run(env, "set -o pipefail; #{stages.join(" | ")}")
    end

    def run(env, command)
      # Explicitly bash: `system(env, string)` would use /bin/sh, which
      # is dash on Debian/Ubuntu and does not support pipefail.
      system(env, "bash", "-c", command) or
        raise CommandFailed.new("Command failed: #{command}",
                                exitstatus: $?&.exitstatus)
    end

    # Run `argv` as a single command — no shell involved at all.
    def execute(env, argv)
      system(env, *argv) or
        raise CommandFailed.new("Command failed: #{argv.join(" ")}",
                                exitstatus: $?&.exitstatus)
    end

    # Run `argv` (no shell involved) and return its standard output.
    def capture(env, argv)
      output = IO.popen(env, argv, &:read)
      status = $?
      unless status.success?
        raise CommandFailed.new("Command failed: #{argv.join(" ")}",
                                exitstatus: status.exitstatus)
      end

      output
    end

    # Pure-Ruby PATH lookup — no shell, so the binary name can never be
    # interpreted as anything but a filename.
    def available?(binary)
      ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? do |dir|
        path = File.join(dir, binary)
        File.file?(path) && File.executable?(path)
      end
    end
  end
end
