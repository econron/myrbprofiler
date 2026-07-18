# frozen_string_literal: true

RSpec.describe HeapProfileRunner::OutputPathBuilder do
  subject(:builder) do
    described_class.new(
      output_directory: output_directory,
      uuid_generator: -> { uuids.shift }
    )
  end

  let(:output_directory) { "/tmp/profiles" }
  let(:started_at) { Time.utc(2026, 7, 18, 1, 30, 0, 123_456) }
  let(:uuids) do
    %w[
      550e8400-e29b-41d4-a716-446655440000
      550e8400-e29b-41d4-a716-446655440001
    ]
  end

  it "sanitizes unsafe characters while preserving a unique suffix" do
    path = builder.build(name: " CSV / Import! 日本語 ", started_at: started_at)

    expect(path).to eq(
      "/tmp/profiles/csv-import-20260718T013000123456Z-550e8400e29b41d4a716446655440000"
    )
    expect(builder.generated_directory?(path)).to be(true)
  end

  it "uses a safe fallback for a fully non-ASCII name" do
    path = builder.build(name: "日本語", started_at: started_at)

    expect(File.basename(path)).to start_with("profile-")
  end

  it "does not allow directory traversal" do
    path = builder.build(name: "../../etc/passwd", started_at: started_at)

    expect(path).to start_with("/tmp/profiles/")
    expect(path).not_to include("..")
    expect(File.dirname(path)).to eq("/tmp/profiles")
  end

  it "does not collide for the same name and timestamp" do
    first = builder.build(name: "same", started_at: started_at)
    second = builder.build(name: "same", started_at: started_at)

    expect(first).not_to eq(second)
  end

  it "rejects unsafe UUID generator output" do
    unsafe = described_class.new(output_directory: output_directory, uuid_generator: -> { "../escape" })

    expect { unsafe.build(name: "name", started_at: started_at) }
      .to raise_error(SecurityError, "UUID generator returned an unsafe value")
  end

  it "recognizes only strict descendants with generated basenames" do
    expect(builder.within_root?("/tmp/profiles/example")).to be(true)
    expect(builder.within_root?("/tmp/profiles")).to be(false)
    expect(builder.within_root?("/tmp/profiles-elsewhere/example")).to be(false)
    expect(builder.generated_directory?("/tmp/profiles/arbitrary")).to be(false)
  end
end
