# frozen_string_literal: true

RSpec.describe HeapProfileRunner::Configuration do
  describe "defaults without Rails" do
    it "uses disabled-by-default, non-Rails settings" do
      configuration = described_class.new

      expect(configuration.enabled).to be_nil
      expect(configuration.output_directory).to eq(File.join(Dir.tmpdir, "heap-profiler"))
      expect(configuration.logger).to be_a(Logger)
      expect(configuration.archive).to be(false)
      expect(configuration.delete_after_upload).to be(false)
      expect(configuration.uploader).to be_nil
      expect(configuration.metadata).to eq({})
      expect(configuration.synchronize).to be(true)
      expect(configuration.raise_on_postprocess_error).to be(false)
    end
  end

  describe "defaults with Rails" do
    it "uses Rails.root and Rails.logger without requiring Rails" do
      rails = class_double("Rails", root: Pathname("/app"), logger: MemoryLogger.new)
      stub_const("Rails", rails)

      configuration = described_class.new

      expect(configuration.output_directory).to eq(Pathname("/app/tmp/heap-profiler"))
      expect(configuration.logger).to equal(rails.logger)
    end

    it "falls back when a partial Rails constant has no usable defaults" do
      stub_const("Rails", Module.new)

      configuration = described_class.new

      expect(configuration.output_directory).to eq(File.join(Dir.tmpdir, "heap-profiler"))
      expect(configuration.logger).to be_a(Logger)
    end
  end
end

RSpec.describe HeapProfileRunner do
  describe ".configure" do
    it "changes and returns the process-wide configuration" do
      returned = described_class.configure do |config|
        config.enabled = true
        config.archive = true
      end

      expect(returned).to equal(described_class.configuration)
      expect(returned.enabled).to be(true)
      expect(returned.archive).to be(true)
    end

    it "requires a block" do
      expect { described_class.configure }.to raise_error(ArgumentError, "a block is required")
    end
  end

  describe ".reset_configuration!" do
    it "replaces customized settings with fresh defaults" do
      original = described_class.configuration
      original.enabled = true

      reset = described_class.reset_configuration!

      expect(reset).not_to equal(original)
      expect(reset.enabled).to be_nil
    end
  end
end
