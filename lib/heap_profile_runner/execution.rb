# frozen_string_literal: true

module HeapProfileRunner
  # Immutable details returned by {HeapProfileRunner.capture}.
  class Execution
    attr_reader :value,
                :name,
                :output_path,
                :archive_path,
                :upload_result,
                :elapsed_seconds,
                :started_at,
                :finished_at,
                :metadata

    # Creates an execution result.
    def initialize(value:, profiled:, name:, output_path:, archive_path:, upload_result:,
                   elapsed_seconds:, started_at:, finished_at:, metadata:)
      @value = value
      @profiled = profiled
      @name = name
      @output_path = output_path
      @archive_path = archive_path
      @upload_result = upload_result
      @elapsed_seconds = elapsed_seconds
      @started_at = started_at
      @finished_at = finished_at
      @metadata = metadata.dup.freeze
      freeze
    end

    # Returns whether Shopify heap-profiler ran for this execution.
    def profiled?
      @profiled
    end
  end
end
