# frozen_string_literal: true

require "tempfile"

RSpec.describe Db2Rclone::Shell do
  describe ".pipe" do
    it "succeeds when all stages succeed" do
      expect(described_class.pipe({}, "true", "true")).to be true
    end

    it "fails when the last stage fails" do
      expect { described_class.pipe({}, "true", "false") }
        .to raise_error(Db2Rclone::Error, /Command failed/)
    end

    it "fails when an early stage fails, even if later stages succeed" do
      # Requires pipefail — /bin/sh (dash) would report success here.
      expect { described_class.pipe({}, "false", "cat") }
        .to raise_error(Db2Rclone::Error, /Command failed/)
    end

    it "passes the environment to the pipeline" do
      Tempfile.create("pipe") do |file|
        described_class.pipe({ "GREETING" => "hello" },
                             "printf '%s' \"$GREETING\"",
                             "cat > #{file.path}")

        expect(File.read(file.path)).to eq "hello"
      end
    end
  end

  describe ".capture" do
    it "returns the command's standard output" do
      expect(described_class.capture({}, ["echo", "hi"])).to eq "hi\n"
    end

    it "raises when the command fails" do
      expect { described_class.capture({}, ["false"]) }
        .to raise_error(Db2Rclone::Error, /Command failed/)
    end
  end

  describe ".available?" do
    it "finds binaries on the PATH" do
      expect(described_class.available?("echo")).to be true
      expect(described_class.available?("definitely-not-a-binary")).to be false
    end
  end
end
