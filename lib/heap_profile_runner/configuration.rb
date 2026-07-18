# frozen_string_literal: true

require "logger"
require "tmpdir"

module HeapProfileRunner
  # Stores process-wide defaults used by profile executions.
  class Configuration
    attr_accessor :enabled,
                  :output_directory,
                  :logger,
                  :archive,
                  :delete_after_upload,
                  :uploader,
                  :metadata,
                  :synchronize,
                  :raise_on_postprocess_error

    # Builds a configuration using Rails defaults when Rails is already loaded.
    def initialize
      @enabled = nil
      @output_directory = default_output_directory
      @logger = default_logger
      @archive = false
      @delete_after_upload = false
      @uploader = nil
      @metadata = {}
      @synchronize = true
      @raise_on_postprocess_error = false
    end

    private

    def default_output_directory
      return rails_root.join("tmp", "heap-profiler") if rails_root

      File.join(Dir.tmpdir, "heap-profiler")
    end

    def default_logger
      return rails_logger if rails_logger

      Logger.new($stdout)
    end

    def rails_root
      return unless defined?(::Rails) && ::Rails.respond_to?(:root)

      ::Rails.root
    end

    def rails_logger
      return unless defined?(::Rails) && ::Rails.respond_to?(:logger)

      ::Rails.logger
    end
  end
end
