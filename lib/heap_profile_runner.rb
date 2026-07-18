# frozen_string_literal: true

require_relative "heap_profile_runner/version"
require_relative "heap_profile_runner/configuration"
require_relative "heap_profile_runner/execution"
require_relative "heap_profile_runner/output_path_builder"
require_relative "heap_profile_runner/logger_adapter"
require_relative "heap_profile_runner/metadata_writer"
require_relative "heap_profile_runner/archiver"
require_relative "heap_profile_runner/uploader"
require_relative "heap_profile_runner/runner"

# Public API for profiling arbitrary Ruby blocks with Shopify heap-profiler.
module HeapProfileRunner
  CONFIGURATION_MUTEX = Mutex.new

  class << self
    # Yields the process-wide configuration and returns it.
    def configure
      raise ArgumentError, "a block is required" unless block_given?

      yield(configuration)
      configuration
    end

    # Returns the current process-wide configuration.
    def configuration
      return @configuration if @configuration

      CONFIGURATION_MUTEX.synchronize { @configuration ||= Configuration.new }
    end

    # Replaces the process-wide configuration with fresh defaults.
    def reset_configuration!
      CONFIGURATION_MUTEX.synchronize { @configuration = Configuration.new }
    end

    # Runs a block and returns its original value.
    def run(name:, enabled: nil, metadata: {}, &block)
      Runner.new(configuration).run(name: name, enabled: enabled, metadata: metadata, &block)
    end

    # Runs a block and returns an {Execution} with profiling details.
    def capture(name:, enabled: nil, metadata: {}, &block)
      Runner.new(configuration).capture(name: name, enabled: enabled, metadata: metadata, &block)
    end
  end
end
