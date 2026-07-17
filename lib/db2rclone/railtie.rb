# frozen_string_literal: true

module Db2Rclone
  class Railtie < Rails::Railtie
    rake_tasks do
      load File.expand_path("../tasks/db2rclone.rake", __dir__)
    end
  end
end
