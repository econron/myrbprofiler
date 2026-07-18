# frozen_string_literal: true

require "json"
require "time"

module HeapProfileRunner
  # Writes portable JSON metadata alongside heap-profiler artifacts.
  class MetadataWriter
    class UnsupportedValueError < TypeError; end

    # Creates a writer that reports recoverable failures through +logger+.
    def initialize(logger:)
      @logger = logger
    end

    # Writes metadata.json and returns true on success or false on a recoverable failure.
    def write(output_path:, name:, started_at:, finished_at:, elapsed_seconds:, metadata:)
      payload = {
        name: name,
        started_at: iso8601(started_at),
        finished_at: iso8601(finished_at),
        elapsed_seconds: elapsed_seconds,
        ruby_version: RUBY_VERSION,
        ruby_platform: RUBY_PLATFORM,
        pid: Process.pid,
        profiled: true,
        metadata: json_safe(metadata)
      }
      File.write(
        File.join(output_path, "metadata.json"),
        JSON.pretty_generate(payload, ascii_only: true)
      )
      true
    rescue UnsupportedValueError, JSON::GeneratorError, SystemCallError, IOError => error
      log_failure(name, output_path, error)
      false
    end

    private

    def iso8601(time)
      time.utc.iso8601(6)
    end

    def json_safe(value)
      case value
      when Hash
        value.to_h { |key, nested| [json_key(key), json_safe(nested)] }
      when Array
        value.map { |nested| json_safe(nested) }
      when String, Integer, TrueClass, FalseClass, NilClass
        value
      when Float
        raise UnsupportedValueError, "metadata contains a non-finite Float" unless value.finite?

        value
      else
        raise UnsupportedValueError, "metadata contains unsupported #{value.class}"
      end
    end

    def json_key(key)
      return key if key.is_a?(String)
      return key.to_s if key.is_a?(Symbol)

      raise UnsupportedValueError, "metadata contains unsupported key #{key.class}"
    end

    def log_failure(name, output_path, error)
      @logger.warn(
        event: "heap_profile_metadata_failed",
        name: name,
        output_path: output_path,
        error_class: error.class.name,
        error_message: error.message,
        pid: Process.pid
      )
    end
  end
end
