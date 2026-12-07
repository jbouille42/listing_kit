# frozen_string_literal: true

source "https://rubygems.org"

gemspec

# Development and test only: the gem's runtime dependencies are in the gemspec
# (activesupport, actionpack, activerecord).
group :development, :test do
  gem "actionpack", "~> 8.1"
  gem "activerecord", "~> 8.1"
  gem "minitest"
  gem "rake"

  # Databases
  gem "pg"
  gem "sqlite3", ">= 2.1"
  gem "trilogy"

  # Libraries used by the tests directly
  gem "base64"
  gem "rack-test"
  gem "simplecov", require: false

  # Integration tests with authorization and serialization libraries
  gem "alba"
  gem "blueprinter"
  gem "pundit"
end
