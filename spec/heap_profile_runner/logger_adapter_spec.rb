# frozen_string_literal: true

RSpec.describe HeapProfileRunner::LoggerAdapter do
  it "passes Hash payloads through to a compatible logger" do
    logger = MemoryLogger.new
    payload = { event: "example" }

    described_class.new(logger).info(payload)

    expect(logger.entries).to eq([[:info, payload]])
  end

  it "falls back to JSON for a logger that rejects Hash payloads" do
    logger = Class.new do
      attr_reader :message

      def info(message)
        raise TypeError if message.is_a?(Hash)

        @message = message
      end
    end.new

    described_class.new(logger).info(event: "example")

    expect(JSON.parse(logger.message)).to eq("event" => "example")
  end

  it "never leaks logger errors into the caller" do
    logger = Class.new do
      def error(_payload)
        raise "logger unavailable"
      end
    end.new

    expect { described_class.new(logger).error(event: "example") }.not_to raise_error
    expect { described_class.new(nil).warn(event: "example") }.not_to raise_error
  end
end
