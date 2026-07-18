# frozen_string_literal: true

require "fileutils"
require "time"

module HeapProfileRunner
  # Coordinates profiling, post-processing, uploading, and cleanup.
  class Runner
    PROFILE_MUTEX = Mutex.new
    THREAD_ACTIVE_KEY = :heap_profile_runner_active
    TRUE_ENV_VALUES = %w[true 1 yes on].freeze

    Measurement = Struct.new(
      :value,
      :name,
      :output_path,
      :elapsed_seconds,
      :started_at,
      :finished_at,
      keyword_init: true
    )

    # Creates a runner backed by the supplied process-wide configuration.
    def initialize(configuration)
      @configuration = configuration
    end

    # Runs a block and returns its original value.
    def run(name:, enabled: nil, metadata: {}, &block)
      normalized_name = validate!(name, block)
      return yield unless enabled?(enabled)
      return nested_run(normalized_name, &block) if active?

      capture_profiled(normalized_name, metadata, &block).value
    end

    # Runs a block and returns an {Execution} containing profiling details.
    def capture(name:, enabled: nil, metadata: {}, &block)
      normalized_name = validate!(name, block)
      merged_metadata = merge_metadata(metadata)
      return capture_unprofiled(normalized_name, merged_metadata, &block) unless enabled?(enabled)
      return nested_capture(normalized_name, merged_metadata, &block) if active?

      capture_profiled(normalized_name, merged_metadata, metadata_merged: true, &block)
    end

    private

    def enabled?(explicit)
      return explicit unless explicit.nil?
      return @configuration.enabled unless @configuration.enabled.nil?

      TRUE_ENV_VALUES.include?(ENV.fetch("HEAP_PROFILE_ENABLED", "").downcase)
    end

    def validate!(name, block)
      raise ArgumentError, "a block is required" unless block
      raise ArgumentError, "name must not be nil or empty" if name.nil? || name.to_s.strip.empty?

      name.to_s
    end

    def merge_metadata(metadata)
      configured = @configuration.metadata || {}
      raise ArgumentError, "configured metadata must be a Hash" unless configured.is_a?(Hash)
      raise ArgumentError, "metadata must be a Hash" unless metadata.is_a?(Hash)

      configured.merge(metadata)
    end

    def capture_unprofiled(name, metadata)
      started_at = Time.now.utc
      started_clock = monotonic_now
      value = yield
      finished_at = Time.now.utc
      Execution.new(
        value: value,
        profiled: false,
        name: name,
        output_path: nil,
        archive_path: nil,
        upload_result: nil,
        elapsed_seconds: monotonic_now - started_clock,
        started_at: started_at,
        finished_at: finished_at,
        metadata: metadata
      )
    end

    def capture_profiled(name, metadata, metadata_merged: false, &block)
      merged_metadata = metadata_merged ? metadata : merge_metadata(metadata)
      settings = settings_snapshot
      logger = LoggerAdapter.new(settings.fetch(:logger))
      builder = OutputPathBuilder.new(output_directory: settings.fetch(:output_directory))
      measurement = synchronize(settings.fetch(:synchronize)) do
        measure(name, builder, logger, &block)
      end
      postprocess(measurement, merged_metadata, settings, builder, logger)
    end

    def synchronize(enabled, &block)
      return yield unless enabled

      PROFILE_MUTEX.synchronize(&block)
    end

    def measure(name, builder, logger, &block)
      started_at = Time.now.utc
      started_clock = monotonic_now
      output_path = builder.build(name: name, started_at: started_at)
      logger.info(started_payload(name, output_path))
      value = with_active { profile(output_path, &block) }
      finished_at = Time.now.utc
      Measurement.new(
        value: value,
        name: name,
        output_path: output_path,
        elapsed_seconds: monotonic_now - started_clock,
        started_at: started_at,
        finished_at: finished_at
      )
    rescue LoadError, StandardError => error
      logger.error(failed_payload(name, output_path, started_clock, error))
      raise
    end

    def profile(output_path)
      Kernel.require("heap-profiler")
      value = nil
      HeapProfiler.report(output_path) { value = yield }
      value
    end

    def with_active
      previous = Thread.current.thread_variable_get(THREAD_ACTIVE_KEY)
      Thread.current.thread_variable_set(THREAD_ACTIVE_KEY, true)
      yield
    ensure
      Thread.current.thread_variable_set(THREAD_ACTIVE_KEY, previous)
    end

    def active?
      Thread.current.thread_variable_get(THREAD_ACTIVE_KEY)
    end

    def nested_run(name)
      nested_logger.debug(event: "heap_profile_nested_skipped", name: name, pid: Process.pid)
      yield
    end

    def nested_capture(name, metadata, &block)
      nested_logger.debug(event: "heap_profile_nested_skipped", name: name, pid: Process.pid)
      capture_unprofiled(name, metadata, &block)
    end

    def nested_logger
      LoggerAdapter.new(@configuration.logger)
    end

    def postprocess(measurement, metadata, settings, builder, logger)
      write_metadata(measurement, metadata, logger)
      archive_path = create_archive(measurement, settings, logger)
      upload_result, uploaded = upload(measurement, metadata, archive_path, settings, logger)
      cleanup(
        measurement: measurement,
        archive_path: archive_path,
        uploaded: uploaded,
        settings: settings,
        builder: builder,
        logger: logger
      )
      logger.info(completed_payload(measurement, archive_path))
      execution(measurement, metadata, archive_path, upload_result)
    end

    def write_metadata(measurement, metadata, logger)
      MetadataWriter.new(logger: logger).write(
        output_path: measurement.output_path,
        name: measurement.name,
        started_at: measurement.started_at,
        finished_at: measurement.finished_at,
        elapsed_seconds: measurement.elapsed_seconds,
        metadata: metadata
      )
    end

    def create_archive(measurement, settings, logger)
      return unless settings.fetch(:archive)

      Archiver.new.archive(measurement.output_path)
    rescue StandardError => error
      logger.warn(postprocess_failure_payload("heap_profile_archive_failed", measurement, error))
      raise if settings.fetch(:raise_on_postprocess_error)

      nil
    end

    def upload(measurement, metadata, archive_path, settings, logger)
      uploader = settings.fetch(:uploader)
      return [nil, false] unless uploader

      path = archive_path || measurement.output_path
      logger.info(upload_payload("heap_profile_upload_started", measurement, path))
      result = Uploader.upload(uploader, path: path, context: upload_context(measurement, metadata))
      logger.info(upload_payload("heap_profile_upload_completed", measurement, path))
      [result, true]
    rescue StandardError => error
      logger.error(postprocess_failure_payload("heap_profile_upload_failed", measurement, error, path))
      raise if settings.fetch(:raise_on_postprocess_error)

      [nil, false]
    end

    def cleanup(measurement:, archive_path:, uploaded:, settings:, builder:, logger:)
      return unless uploaded && settings.fetch(:delete_after_upload)

      delete_directory(measurement.output_path, builder)
      delete_archive(archive_path, measurement.output_path, builder) if archive_path
    rescue SystemCallError, IOError, SecurityError => error
      logger.warn(postprocess_failure_payload("heap_profile_delete_failed", measurement, error, archive_path))
      raise if settings.fetch(:raise_on_postprocess_error)
    end

    def delete_directory(path, builder)
      unless builder.generated_directory?(path)
        raise SecurityError, "refusing to delete unrecognized profile directory"
      end

      FileUtils.remove_entry_secure(path)
    end

    def delete_archive(path, directory_path, builder)
      valid = path == "#{directory_path}.tar.gz" && builder.generated_directory?(directory_path)
      raise SecurityError, "refusing to delete unrecognized profile archive" unless valid

      FileUtils.rm_f(path)
    end

    def execution(measurement, metadata, archive_path, upload_result)
      Execution.new(
        value: measurement.value,
        profiled: true,
        name: measurement.name,
        output_path: measurement.output_path,
        archive_path: archive_path,
        upload_result: upload_result,
        elapsed_seconds: measurement.elapsed_seconds,
        started_at: measurement.started_at,
        finished_at: measurement.finished_at,
        metadata: metadata
      )
    end

    def settings_snapshot
      {
        output_directory: @configuration.output_directory,
        logger: @configuration.logger,
        archive: @configuration.archive,
        delete_after_upload: @configuration.delete_after_upload,
        uploader: @configuration.uploader,
        synchronize: @configuration.synchronize,
        raise_on_postprocess_error: @configuration.raise_on_postprocess_error
      }
    end

    def started_payload(name, output_path)
      { event: "heap_profile_started", name: name, output_path: output_path, pid: Process.pid }
    end

    def failed_payload(name, output_path, started_clock, error)
      {
        event: "heap_profile_failed",
        name: name,
        output_path: output_path,
        elapsed_seconds: monotonic_now - started_clock,
        error_class: error.class.name,
        error_message: error.message,
        pid: Process.pid
      }
    end

    def completed_payload(measurement, archive_path)
      {
        event: "heap_profile_completed",
        name: measurement.name,
        output_path: measurement.output_path,
        archive_path: archive_path,
        elapsed_seconds: measurement.elapsed_seconds,
        pid: Process.pid
      }
    end

    def upload_payload(event, measurement, path)
      {
        event: event,
        name: measurement.name,
        output_path: measurement.output_path,
        archive_path: path.end_with?(".tar.gz") ? path : nil,
        elapsed_seconds: measurement.elapsed_seconds,
        pid: Process.pid
      }
    end

    def postprocess_failure_payload(event, measurement, error, path = nil)
      {
        event: event,
        name: measurement.name,
        output_path: measurement.output_path,
        archive_path: path&.end_with?(".tar.gz") ? path : nil,
        elapsed_seconds: measurement.elapsed_seconds,
        error_class: error.class.name,
        error_message: error.message,
        pid: Process.pid
      }
    end

    def upload_context(measurement, metadata)
      {
        name: measurement.name,
        started_at: measurement.started_at,
        finished_at: measurement.finished_at,
        metadata: metadata
      }
    end

    def monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
