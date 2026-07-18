# frozen_string_literal: true

require "find"
require "rubygems/package"
require "tempfile"
require "zlib"

module HeapProfileRunner
  # Compresses a generated profile directory into a tar.gz without shelling out.
  class Archiver
    class UnsupportedEntryError < StandardError; end

    # Archives +directory_path+ next to the source directory and returns the archive path.
    def archive(directory_path)
      source = File.expand_path(File.path(directory_path))
      validate_source!(source)
      destination = "#{source}.tar.gz"
      raise ArgumentError, "archive already exists: #{destination}" if File.exist?(destination)

      temporary = Tempfile.new(["heap-profile-runner", ".tar.gz"], File.dirname(source))
      temporary.close
      write_archive(source, temporary.path)
      File.rename(temporary.path, destination)
      destination
    ensure
      temporary&.close!
    end

    private

    def validate_source!(source)
      raise ArgumentError, "profile directory does not exist: #{source}" unless File.directory?(source)
      raise SecurityError, "profile directory cannot be a symlink" if File.symlink?(source)
    end

    def write_archive(source, temporary_path)
      Zlib::GzipWriter.open(temporary_path) do |gzip|
        Gem::Package::TarWriter.new(gzip) do |tar|
          add_tree(tar, source)
        end
      end
    end

    def add_tree(tar, source)
      parent = File.dirname(source)
      Find.find(source) do |path|
        add_entry(tar, path, path.delete_prefix("#{parent}#{File::SEPARATOR}"))
      end
    end

    def add_entry(tar, path, relative_path)
      stat = File.lstat(path)
      if stat.directory?
        tar.mkdir(relative_path, stat.mode)
      elsif stat.file?
        add_file(tar, path, relative_path, stat.mode)
      else
        raise UnsupportedEntryError, "unsupported profile entry: #{relative_path}"
      end
    end

    def add_file(tar, path, relative_path, mode)
      tar.add_file_simple(relative_path, mode, File.size(path)) do |entry|
        File.open(path, "rb") { |file| IO.copy_stream(file, entry) }
      end
    end
  end
end
