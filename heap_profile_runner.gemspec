# frozen_string_literal: true

require_relative "lib/heap_profile_runner/version"

Gem::Specification.new do |spec|
  spec.name = "heap_profile_runner"
  spec.version = HeapProfileRunner::VERSION
  spec.authors = ["econron"]

  spec.summary = "Safely run Shopify heap-profiler around arbitrary Ruby blocks"
  spec.description = "Profiles selected Ruby blocks and manages their local and uploaded artifacts."
  spec.homepage = "https://github.com/econron/myrbprofiler"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "#{spec.homepage}/tree/main"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*.rb", "LICENSE", "README.md"]
  spec.require_paths = ["lib"]

  spec.add_dependency "heap-profiler", ">= 0.7", "< 1.0"
  spec.add_dependency "logger", ">= 1.5", "< 2.0"
end
