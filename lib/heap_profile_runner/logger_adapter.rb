# frozen_string_literal: true

require "json"

module HeapProfileRunner
  # Sends structured payloads to Rails and standard Ruby loggers without raising.
  class LoggerAdapter
    # Creates an adapter for +logger+. A nil logger disables logging.
    def initialize(logger)
      @logger = logger
    end

    # Logs an informational payload.
    def info(payload)
      log(:info, payload)
    end

    # Logs a warning payload.
    def warn(payload)
      log(:warn, payload)
    end

    # Logs an error payload.
    def error(payload)
      log(:error, payload)
    end

    # Logs a debug payload.
    def debug(payload)
      log(:debug, payload)
    end

    private

    def log(level, payload)
      return unless @logger

      @logger.public_send(level, payload)
    rescue ArgumentError, TypeError
      log_as_json(level, payload)
    rescue StandardError
      nil
    end

    def log_as_json(level, payload)
      @logger.public_send(level, JSON.generate(payload))
    rescue StandardError
      nil
    end
  end
end
