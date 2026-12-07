# frozen_string_literal: true

require_relative "lib/listing_kit/version"

Gem::Specification.new do |spec|
  spec.name = "listing_kit"
  spec.version = ListingKit::VERSION
  spec.authors = ["Johann Bouillet"]
  spec.summary = "Declarative filtering, sorting and pagination for Rails index endpoints"
  spec.description = "Controller DSL (filterable, sortable, paginate) with offset or keyset cursor pagination."
  spec.homepage = "https://github.com/jbouille42/listing_kit"
  spec.license = "MIT"
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "rubygems_mfa_required" => "true"
  }
  spec.required_ruby_version = ">= 3.2"

  spec.files = Dir["lib/**/*", "README.md", "LICENSE", "CHANGELOG.md"]
  spec.require_paths = ["lib"]

  spec.add_dependency "actionpack", ">= 7.0", "< 9"
  spec.add_dependency "activerecord", ">= 7.0", "< 9"
  spec.add_dependency "activesupport", ">= 7.0", "< 9"
end
