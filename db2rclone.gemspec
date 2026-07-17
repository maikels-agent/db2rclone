# frozen_string_literal: true

require_relative "lib/db2rclone/version"

Gem::Specification.new do |spec|
  spec.name = "db2rclone"
  spec.version = Db2Rclone::VERSION
  spec.authors = ["Maikel Linke"]

  spec.summary = "Database backups to any rclone-supported storage."
  spec.description = <<~DESC
    A spiritual successor to db2fog. Dumps MySQL/MariaDB or PostgreSQL
    databases and ships the compressed dump to any rclone-supported
    storage backend (S3, Swift/Rackspace, B2, GCS, ...). No runtime gem
    dependencies — only the rclone binary. Ships rake tasks for backup,
    list, prune (retention policy), and restore.
  DESC
  spec.homepage = "https://github.com/openfoodfoundation/db2rclone"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.1"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*", "LICENSE.txt", "README.md", "CHANGELOG.md",
                   "db2rclone.yml.example"]
  spec.require_paths = ["lib"]

  # No runtime dependencies: rclone and mysqldump/pg_dump are system
  # binaries; Rails integration is optional via the Railtie.
  spec.add_development_dependency "rake", "~> 13.0"
  spec.add_development_dependency "rspec", "~> 3.12"
end
