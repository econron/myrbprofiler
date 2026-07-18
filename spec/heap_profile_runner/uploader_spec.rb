# frozen_string_literal: true

RSpec.describe HeapProfileRunner::Uploader do
  let(:context) { { name: "example" } }

  it "calls a Proc with keyword arguments" do
    uploader = ->(path:, context:) { [path, context] }

    expect(described_class.upload(uploader, path: "/tmp/profile", context: context))
      .to eq(["/tmp/profile", context])
  end

  it "calls an object implementing upload" do
    uploader = instance_double("Uploader")
    allow(uploader).to receive(:upload).and_return(:uploaded)

    result = described_class.upload(uploader, path: "/tmp/profile", context: context)

    expect(result).to eq(:uploaded)
    expect(uploader).to have_received(:upload).with(path: "/tmp/profile", context: context)
  end

  it "rejects unsupported uploaders" do
    expect { described_class.upload(Object.new, path: "/tmp/profile", context: context) }
      .to raise_error(ArgumentError, /must be a Proc/)
  end
end
