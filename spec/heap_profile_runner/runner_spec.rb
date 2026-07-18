# frozen_string_literal: true

RSpec.describe HeapProfileRunner do
  let(:logger) { MemoryLogger.new }
  let(:profiler) { Module.new }
  let(:output_directory) { @output_directory }

  around do |example|
    Dir.mktmpdir("heap-profile-runner-spec") do |directory|
      @output_directory = directory
      example.run
    end
  end

  before do
    described_class.configure do |config|
      config.output_directory = output_directory
      config.logger = logger
    end
    stub_const("HeapProfiler", profiler)
    allow(Kernel).to receive(:require).with("heap-profiler").and_return(true)
    allow(profiler).to receive(:report) do |path, &block|
      FileUtils.mkdir_p(path)
      File.write(File.join(path, "allocated.heap"), "heap")
      block.call
    end
  end

  describe ".run" do
    it "directly runs a disabled block exactly once and preserves its value" do
      calls = 0
      expect(Kernel).not_to receive(:require).with("heap-profiler")

      value = described_class.run(name: "disabled", enabled: false) do
        calls += 1
        { success: true }
      end

      expect(value).to eq(success: true)
      expect(calls).to eq(1)
      expect(profiler).not_to have_received(:report)
      expect(logger.entries).to be_empty
    end

    it "does not add logging to exceptions in the disabled fast path" do
      error = Class.new(StandardError).new("failed")

      expect { described_class.run(name: "disabled", enabled: false) { raise error } }
        .to(raise_error { |raised| expect(raised).to equal(error) })
      expect(logger.entries).to be_empty
    end

    it "uses HeapProfiler.report when enabled and preserves the block value" do
      value = described_class.run(name: "enabled", enabled: true) { :original_value }

      expect(value).to eq(:original_value)
      expect(profiler).to have_received(:report).once do |path|
        expect(path).to start_with("#{output_directory}/enabled-")
      end
    end

    it "requires a block" do
      expect { described_class.run(name: "missing", enabled: false) }
        .to raise_error(ArgumentError, "a block is required")
    end

    it "rejects nil and blank names" do
      expect { described_class.run(name: nil, enabled: false) { :value } }
        .to raise_error(ArgumentError, /name/)
      expect { described_class.run(name: " \t", enabled: false) { :value } }
        .to raise_error(ArgumentError, /name/)
    end

    it "re-raises the same business exception with its original backtrace and logs failure" do
      error = Class.new(StandardError).new("business failed")
      original_backtrace = nil

      expect do
        described_class.run(name: "failure", enabled: true) do
          raise error
        ensure
          original_backtrace = error.backtrace
        end
      end.to(
        raise_error do |raised|
          expect(raised).to equal(error)
          expect(raised.backtrace).to eq(original_backtrace)
        end
      )

      failure = event_payload("heap_profile_failed")
      expect(failure).to include(
        name: "failure",
        error_class: error.class.name,
        error_message: "business failed",
        pid: Process.pid
      )
    end

    it "does not upload when the business block fails" do
      uploader = proc { raise "must not run" }
      described_class.configuration.uploader = uploader

      expect { described_class.run(name: "failure", enabled: true) { raise "failed" } }
        .to raise_error(RuntimeError, "failed")
      expect(logger.entries.map { |_, payload| payload[:event] })
        .not_to include("heap_profile_upload_started")
    end

    it "re-raises heap-profiler load failures without running the block" do
      allow(Kernel).to receive(:require).with("heap-profiler").and_raise(LoadError, "missing dependency")
      block_called = false

      expect do
        described_class.run(name: "load-failure", enabled: true) { block_called = true }
      end.to raise_error(LoadError, "missing dependency")

      expect(block_called).to be(false)
      expect(event_payload("heap_profile_failed")[:error_class]).to eq("LoadError")
    end

    it "re-raises heap-profiler startup failures instead of falling back" do
      startup_error = Class.new(StandardError).new("cannot start")
      allow(profiler).to receive(:report).and_raise(startup_error)
      block_called = false

      expect do
        described_class.run(name: "startup-failure", enabled: true) { block_called = true }
      end.to(raise_error { |raised| expect(raised).to equal(startup_error) })

      expect(block_called).to be(false)
    end
  end

  describe "enabled precedence" do
    it "is effectively disabled when no source enables it" do
      expect(Kernel).not_to receive(:require).with("heap-profiler")

      expect(described_class.run(name: "default") { :value }).to eq(:value)
    end

    it "lets an explicit false override configuration and environment" do
      described_class.configuration.enabled = true
      ENV["HEAP_PROFILE_ENABLED"] = "true"

      described_class.run(name: "explicit", enabled: false) { :value }

      expect(profiler).not_to have_received(:report)
    end

    it "lets an explicit true override a false configuration" do
      described_class.configuration.enabled = false

      described_class.run(name: "explicit", enabled: true) { :value }

      expect(profiler).to have_received(:report).once
    end

    it "lets configuration false override a true environment value" do
      described_class.configuration.enabled = false
      ENV["HEAP_PROFILE_ENABLED"] = "yes"

      described_class.run(name: "configured") { :value }

      expect(profiler).not_to have_received(:report)
    end

    %w[true TRUE 1 yes YeS on ON].each do |value|
      it "treats #{value.inspect} in HEAP_PROFILE_ENABLED as true" do
        ENV["HEAP_PROFILE_ENABLED"] = value

        described_class.run(name: "environment") { :value }

        expect(profiler).to have_received(:report).once
      end
    end

    it "treats unrecognized environment values as false" do
      ENV["HEAP_PROFILE_ENABLED"] = "enabled"

      described_class.run(name: "environment") { :value }

      expect(profiler).not_to have_received(:report)
    end
  end

  describe ".capture" do
    it "returns an unprofiled Execution with timing and the original value" do
      execution = described_class.capture(name: "plain", enabled: false) { 1 + 1 }

      expect(execution).to be_a(HeapProfileRunner::Execution)
      expect(execution.value).to eq(2)
      expect(execution.profiled?).to be(false)
      expect(execution.name).to eq("plain")
      expect(execution.output_path).to be_nil
      expect(execution.archive_path).to be_nil
      expect(execution.upload_result).to be_nil
      expect(execution.started_at).to be_a(Time)
      expect(execution.finished_at).to be >= execution.started_at
      expect(execution.elapsed_seconds).to be >= 0
      expect(execution.metadata).to eq({})
    end

    it "returns a profiled Execution and merges metadata with call metadata taking precedence" do
      described_class.configuration.metadata = { environment: "global", region: "ap-northeast-1" }

      execution = described_class.capture(
        name: "csv_import",
        enabled: true,
        metadata: { environment: "request" }
      ) { { success: true } }

      expect(execution.value).to eq(success: true)
      expect(execution.profiled?).to be(true)
      expect(execution.name).to eq("csv_import")
      expect(execution.output_path).to start_with("#{output_directory}/csv-import-")
      expect(execution.archive_path).to be_nil
      expect(execution.upload_result).to be_nil
      expect(execution.elapsed_seconds).to be >= 0
      expect(execution.finished_at).to be >= execution.started_at
      expect(execution.metadata).to eq(environment: "request", region: "ap-northeast-1")
      expect(execution.metadata).to be_frozen
    end

    it "requires Hash metadata" do
      expect { described_class.capture(name: "bad", enabled: false, metadata: []) { :value } }
        .to raise_error(ArgumentError, "metadata must be a Hash")

      described_class.configuration.metadata = []
      expect { described_class.capture(name: "bad", enabled: false) { :value } }
        .to raise_error(ArgumentError, "configured metadata must be a Hash")
    end

    it "writes metadata.json with the original name and runtime details" do
      execution = described_class.capture(
        name: "CSV / 日本語",
        enabled: true,
        metadata: { environment: "staging" }
      ) { :value }
      payload = JSON.parse(File.read(File.join(execution.output_path, "metadata.json")))

      expect(payload.fetch("name")).to eq("CSV / 日本語")
      expect(payload.fetch("metadata")).to eq("environment" => "staging")
      expect(payload.fetch("started_at")).to end_with("Z")
      expect(payload.fetch("finished_at")).to end_with("Z")
      expect(payload.fetch("ruby_version")).to eq(RUBY_VERSION)
      expect(payload.fetch("pid")).to eq(Process.pid)
    end

    it "does not lose the result when user metadata cannot be serialized" do
      execution = described_class.capture(
        name: "metadata-failure",
        enabled: true,
        metadata: { unsafe: Object.new }
      ) { :value }

      expect(execution.value).to eq(:value)
      expect(File.exist?(File.join(execution.output_path, "metadata.json"))).to be(false)
      expect(event_payload("heap_profile_metadata_failed")).not_to be_nil
    end

    it "logs required started and completed fields without expanding user metadata" do
      described_class.capture(
        name: "logged",
        enabled: true,
        metadata: { password: "do-not-log" }
      ) { :value }

      started = event_payload("heap_profile_started")
      completed = event_payload("heap_profile_completed")
      expect(started).to include(name: "logged", pid: Process.pid)
      expect(completed).to include(
        name: "logged",
        output_path: started.fetch(:output_path),
        archive_path: nil,
        pid: Process.pid
      )
      expect(completed[:elapsed_seconds]).to be >= 0
      expect(logger.entries.join).not_to include("do-not-log")
    end
  end

  describe "archiving, uploading, and cleanup" do
    it "archives the profile without deleting its source by default" do
      described_class.configuration.archive = true

      execution = described_class.capture(name: "archive", enabled: true) { :value }

      expect(File.directory?(execution.output_path)).to be(true)
      expect(File.file?(execution.archive_path)).to be(true)
      expect(execution.archive_path).to eq("#{execution.output_path}.tar.gz")
    end

    it "calls a Proc uploader with the selected path and complete context" do
      received = nil
      described_class.configuration.uploader = lambda do |path:, context:|
        received = [path, context]
        { location: "remote" }
      end

      execution = described_class.capture(
        name: "upload",
        enabled: true,
        metadata: { environment: "test" }
      ) { :value }

      path, context = received
      expect(path).to eq(execution.output_path)
      expect(context).to include(
        name: "upload",
        started_at: execution.started_at,
        finished_at: execution.finished_at,
        metadata: { environment: "test" }
      )
      expect(execution.upload_result).to eq(location: "remote")
      expect(event_payload("heap_profile_upload_started")).not_to be_nil
      expect(event_payload("heap_profile_upload_completed")).not_to be_nil
    end

    it "deletes both generated artifacts only after a successful upload" do
      described_class.configure do |config|
        config.archive = true
        config.delete_after_upload = true
        config.uploader = ->(path:, context:) { [path, context.fetch(:name)] }
      end

      execution = described_class.capture(name: "delete", enabled: true) { :value }

      expect(execution.upload_result.last).to eq("delete")
      expect(File.exist?(execution.output_path)).to be(false)
      expect(File.exist?(execution.archive_path)).to be(false)
      expect(File.directory?(output_directory)).to be(true)
    end

    it "does not delete artifacts when no uploader is configured" do
      described_class.configuration.delete_after_upload = true

      execution = described_class.capture(name: "no-uploader", enabled: true) { :value }

      expect(File.directory?(execution.output_path)).to be(true)
    end

    it "preserves local artifacts and the business value after a non-strict upload failure" do
      described_class.configure do |config|
        config.delete_after_upload = true
        config.uploader = ->(**) { raise "upload unavailable" }
      end

      execution = described_class.capture(name: "upload-failure", enabled: true) { :value }

      expect(execution.value).to eq(:value)
      expect(execution.upload_result).to be_nil
      expect(File.directory?(execution.output_path)).to be(true)
      expect(event_payload("heap_profile_upload_failed")).to include(
        error_class: "RuntimeError",
        error_message: "upload unavailable"
      )
    end

    it "raises upload failures in strict mode while preserving local artifacts" do
      described_class.configure do |config|
        config.uploader = ->(**) { raise "strict upload failure" }
        config.delete_after_upload = true
        config.raise_on_postprocess_error = true
      end

      expect { described_class.capture(name: "strict-upload", enabled: true) { :value } }
        .to raise_error(RuntimeError, "strict upload failure")

      output_path = event_payload("heap_profile_started").fetch(:output_path)
      expect(File.directory?(output_path)).to be(true)
    end

    it "falls back to uploading the directory after a non-strict archive failure" do
      uploaded_path = nil
      described_class.configure do |config|
        config.archive = true
        config.uploader = ->(path:, **) { uploaded_path = path }
      end
      allow_any_instance_of(HeapProfileRunner::Archiver)
        .to receive(:archive).and_raise("archive unavailable")

      execution = described_class.capture(name: "archive-failure", enabled: true) { :value }

      expect(execution.archive_path).to be_nil
      expect(uploaded_path).to eq(execution.output_path)
      expect(File.directory?(execution.output_path)).to be(true)
      expect(event_payload("heap_profile_archive_failed")[:error_message]).to eq("archive unavailable")
    end

    it "raises archive failures and skips upload in strict mode" do
      uploader = instance_double("Uploader", upload: nil)
      described_class.configure do |config|
        config.archive = true
        config.uploader = uploader
        config.raise_on_postprocess_error = true
      end
      allow_any_instance_of(HeapProfileRunner::Archiver)
        .to receive(:archive).and_raise("strict archive failure")

      expect { described_class.capture(name: "strict-archive", enabled: true) { :value } }
        .to raise_error(RuntimeError, "strict archive failure")
      expect(uploader).not_to have_received(:upload)
    end

    it "logs cleanup failures without losing a successful business value" do
      described_class.configure do |config|
        config.uploader = ->(**) { :uploaded }
        config.delete_after_upload = true
      end
      allow(FileUtils).to receive(:remove_entry_secure).and_raise(Errno::EACCES, "denied")

      execution = described_class.capture(name: "cleanup-failure", enabled: true) { :value }

      expect(execution.value).to eq(:value)
      expect(event_payload("heap_profile_delete_failed")[:error_class]).to eq("Errno::EACCES")
    end
  end

  describe "synchronization and nesting" do
    it "serializes HeapProfiler.report calls in one process by default" do
      entered = Queue.new
      release = Queue.new
      allow(profiler).to receive(:report) do |path, &block|
        FileUtils.mkdir_p(path)
        entered << true
        release.pop
        block.call
      end

      first = Thread.new { described_class.run(name: "first", enabled: true) { :first } }
      entered.pop
      second = Thread.new { described_class.run(name: "second", enabled: true) { :second } }

      expect { entered.pop(true) }.to raise_error(ThreadError)
      release << true
      expect(first.value).to eq(:first)
      entered.pop
      release << true
      expect(second.value).to eq(:second)
    end

    it "allows concurrent report calls when synchronize is false" do
      described_class.configuration.synchronize = false
      entered = Queue.new
      release = Queue.new
      allow(profiler).to receive(:report) do |path, &block|
        FileUtils.mkdir_p(path)
        entered << true
        release.pop
        block.call
      end

      threads = %w[first second].map do |name|
        Thread.new { described_class.run(name: name, enabled: true) { name } }
      end
      2.times { entered.pop }
      2.times { release << true }

      expect(threads.map(&:value)).to contain_exactly("first", "second")
    end

    it "skips an inner profile without deadlocking and preserves its return value" do
      value = described_class.run(name: "outer", enabled: true) do
        described_class.run(name: "inner", enabled: true) { :inner_value }
      end

      expect(value).to eq(:inner_value)
      expect(profiler).to have_received(:report).once
      expect(event_payload("heap_profile_nested_skipped")).to include(name: "inner")
    end

    it "returns an unprofiled Execution for nested capture" do
      inner = nil
      described_class.run(name: "outer", enabled: true) do
        inner = described_class.capture(name: "inner", enabled: true) { :inner_value }
      end

      expect(inner.value).to eq(:inner_value)
      expect(inner.profiled?).to be(false)
      expect(inner.output_path).to be_nil
      expect(profiler).to have_received(:report).once
    end
  end

  def event_payload(event)
    logger.entries.reverse_each do |_, payload|
      return payload if payload.is_a?(Hash) && payload[:event] == event
    end
    nil
  end
end
