# frozen_string_literal: true

module HeapProfileRunner
  # Invokes either a Proc uploader or an object implementing #upload.
  class Uploader
    # Uploads +path+ using +uploader+ and returns the uploader's result.
    def self.upload(uploader, path:, context:)
      return uploader.call(path: path, context: context) if uploader.is_a?(Proc)
      return uploader.upload(path: path, context: context) if uploader.respond_to?(:upload)

      raise ArgumentError, "uploader must be a Proc or respond to #upload"
    end

    private_class_method :new
  end
end
