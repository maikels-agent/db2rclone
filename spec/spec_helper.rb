# frozen_string_literal: true

require "db2rclone"

# Records every shell interaction instead of executing it, so specs can
# assert on the exact commands and environments the gem would run.
class FakeShell
  Call = Struct.new(:env, :stages)

  attr_reader :pipes, :runs, :executes, :captures
  attr_accessor :capture_output, :capture_exitstatus, :available_binaries

  def initialize(capture_output: "[]", available_binaries: ["rclone"])
    @pipes = []
    @runs = []
    @executes = []
    @captures = []
    @capture_output = capture_output
    @capture_exitstatus = nil
    @available_binaries = available_binaries
  end

  def pipe(env, *stages)
    @pipes << Call.new(env, stages)
    true
  end

  def run(env, command)
    @runs << Call.new(env, [command])
    true
  end

  def execute(env, argv)
    @executes << Call.new(env, argv)
    true
  end

  def capture(env, argv)
    @captures << Call.new(env, argv)
    if @capture_exitstatus
      raise Db2Rclone::CommandFailed.new("Command failed: #{argv.join(" ")}",
                                         exitstatus: @capture_exitstatus)
    end

    @capture_output
  end

  def available?(binary)
    @available_binaries.include?(binary)
  end
end

RSpec.configure do |config|
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  # Integration specs need a real database, rclone, and client binaries.
  config.filter_run_excluding :integration unless ENV["DB2RCLONE_INTEGRATION"]

  config.shared_context_metadata_behavior = :apply_to_host_groups
  config.disable_monkey_patching!
  config.order = :random
  Kernel.srand config.seed
end
