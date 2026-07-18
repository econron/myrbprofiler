# frozen_string_literal: true

RSpec.describe HeapProfileRunner::MetadataWriter do
  subject(:writer) { described_class.new(logger: HeapProfileRunner::LoggerAdapter.new(logger)) }

  let(:logger) { MemoryLogger.new }
  let(:started_at) { Time.utc(2026, 7, 18, 1, 30, 0, 123_456) }
  let(:finished_at) { Time.utc(2026, 7, 18, 1, 30, 1, 456_789) }

  it "writes UTC runtime and user metadata as JSON" do
    Dir.mktmpdir do |output_path|
      result = writer.write(
        output_path: output_path,
        name: "csv_import",
        started_at: started_at,
        finished_at: finished_at,
        elapsed_seconds: 1.333333,
        metadata: { environment: "staging", nested: [true, 1, 1.5, nil] }
      )
      metadata = JSON.parse(File.read(File.join(output_path, "metadata.json")))

      expect(result).to be(true)
      expect(metadata).to include(
        "name" => "csv_import",
        "started_at" => "2026-07-18T01:30:00.123456Z",
        "finished_at" => "2026-07-18T01:30:01.456789Z",
        "ruby_version" => RUBY_VERSION,
        "ruby_platform" => RUBY_PLATFORM,
        "pid" => Process.pid,
        "profiled" => true
      )
      expect(metadata.fetch("metadata")).to eq(
        "environment" => "staging",
        "nested" => [true, 1, 1.5, nil]
      )
    end
  end

  it "warns and returns false for unsupported metadata without writing a file" do
    Dir.mktmpdir do |output_path|
      result = writer.write(
        output_path: output_path,
        name: "bad",
        started_at: started_at,
        finished_at: finished_at,
        elapsed_seconds: 0.1,
        metadata: { unsupported: Object.new }
      )

      expect(result).to be(false)
      expect(File.exist?(File.join(output_path, "metadata.json"))).to be(false)
      expect(logger.entries.last.dig(1, :event)).to eq("heap_profile_metadata_failed")
    end
  end

  it "rejects unsafe metadata keys and non-finite floats recoverably" do
    Dir.mktmpdir do |output_path|
      base = {
        output_path: output_path,
        name: "bad",
        started_at: started_at,
        finished_at: finished_at,
        elapsed_seconds: 0.1
      }

      expect(writer.write(**base, metadata: { 1 => "value" })).to be(false)
      expect(writer.write(**base, metadata: { value: Float::NAN })).to be(false)
    end
  end
end
