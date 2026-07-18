# frozen_string_literal: true

RSpec.describe HeapProfileRunner::Archiver do
  subject(:archiver) { described_class.new }

  it "creates a readable tar.gz and leaves the source directory untouched" do
    Dir.mktmpdir do |root|
      source = File.join(root, "profile")
      nested = File.join(source, "nested")
      FileUtils.mkdir_p(nested)
      File.write(File.join(source, "allocated.heap"), "allocated")
      File.write(File.join(nested, "retained.heap"), "retained")

      archive_path = archiver.archive(source)
      entries = archive_entries(archive_path)

      expect(archive_path).to eq("#{source}.tar.gz")
      expect(entries.fetch("profile/allocated.heap")).to eq("allocated")
      expect(entries.fetch("profile/nested/retained.heap")).to eq("retained")
      expect(File.read(File.join(source, "allocated.heap"))).to eq("allocated")
    end
  end

  it "rejects a missing source" do
    expect { archiver.archive("/definitely/missing/profile") }
      .to raise_error(ArgumentError, /does not exist/)
  end

  it "does not overwrite an existing archive" do
    Dir.mktmpdir do |root|
      source = File.join(root, "profile")
      FileUtils.mkdir_p(source)
      File.write("#{source}.tar.gz", "existing")

      expect { archiver.archive(source) }.to raise_error(ArgumentError, /already exists/)
      expect(File.read("#{source}.tar.gz")).to eq("existing")
    end
  end

  it "rejects symlinks inside the profile" do
    Dir.mktmpdir do |root|
      source = File.join(root, "profile")
      FileUtils.mkdir_p(source)
      File.symlink("/tmp", File.join(source, "outside"))

      expect { archiver.archive(source) }
        .to raise_error(HeapProfileRunner::Archiver::UnsupportedEntryError)
      expect(File.directory?(source)).to be(true)
      expect(File.exist?("#{source}.tar.gz")).to be(false)
    end
  end

  def archive_entries(path)
    entries = {}
    Zlib::GzipReader.open(path) do |gzip|
      Gem::Package::TarReader.new(gzip) do |tar|
        tar.each do |entry|
          entries[entry.full_name] = entry.file? ? entry.read : nil
        end
      end
    end
    entries
  end
end
