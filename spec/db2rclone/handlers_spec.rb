# frozen_string_literal: true

RSpec.describe Db2Rclone::Handlers do
  it "returns a MySQL handler for mysql2, trilogy, and mariadb adapters" do
    %w[mysql2 trilogy mariadb].each do |adapter|
      handler = described_class.for({ "adapter" => adapter })

      expect(handler).to be_a Db2Rclone::Handlers::MySQL
    end
  end

  it "returns a Postgres handler for postgresql and postgis adapters" do
    %w[postgresql postgis].each do |adapter|
      handler = described_class.for({ "adapter" => adapter })

      expect(handler).to be_a Db2Rclone::Handlers::Postgres
    end
  end

  it "raises a helpful error for unsupported adapters" do
    expect { described_class.for({ "adapter" => "sqlite3" }) }
      .to raise_error(Db2Rclone::Error, /No handler for adapter "sqlite3"/)
  end
end
