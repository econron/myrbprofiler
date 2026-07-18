# frozen_string_literal: true

RSpec.describe HeapProfileRunner::Execution do
  it "exposes all capture fields and its profiling predicate" do
    started_at = Time.now.utc
    finished_at = started_at + 1
    execution = described_class.new(
      value: :value,
      profiled: true,
      name: "example",
      output_path: "/tmp/output",
      archive_path: "/tmp/output.tar.gz",
      upload_result: :uploaded,
      elapsed_seconds: 1.0,
      started_at: started_at,
      finished_at: finished_at,
      metadata: { environment: "test" }
    )

    expect(execution.value).to eq(:value)
    expect(execution.profiled?).to be(true)
    expect(execution.name).to eq("example")
    expect(execution.output_path).to eq("/tmp/output")
    expect(execution.archive_path).to eq("/tmp/output.tar.gz")
    expect(execution.upload_result).to eq(:uploaded)
    expect(execution.elapsed_seconds).to eq(1.0)
    expect(execution.started_at).to eq(started_at)
    expect(execution.finished_at).to eq(finished_at)
    expect(execution.metadata).to eq(environment: "test")
    expect(execution).to be_frozen
  end
end
