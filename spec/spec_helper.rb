# frozen_string_literal: true

require "simplecov"

SimpleCov.start do
  add_filter "/spec/"
  minimum_coverage 90
end

require "fileutils"
require "json"
require "logger"
require "pathname"
require "stringio"
require "tmpdir"
require "zlib"
require "rubygems/package"

require "heap_profile_runner"

RSpec.configure do |config|
  config.disable_monkey_patching!
  config.order = :random

  config.before do
    @original_heap_profile_enabled = ENV.fetch("HEAP_PROFILE_ENABLED", :undefined)
    ENV.delete("HEAP_PROFILE_ENABLED")
    HeapProfileRunner.reset_configuration!
    Thread.current.thread_variable_set(HeapProfileRunner::Runner::THREAD_ACTIVE_KEY, nil)
  end

  config.after do
    if @original_heap_profile_enabled == :undefined
      ENV.delete("HEAP_PROFILE_ENABLED")
    else
      ENV["HEAP_PROFILE_ENABLED"] = @original_heap_profile_enabled
    end
    Thread.current.thread_variable_set(HeapProfileRunner::Runner::THREAD_ACTIVE_KEY, nil)
    HeapProfileRunner.reset_configuration!
  end
end

class MemoryLogger
  attr_reader :entries

  def initialize
    @entries = []
  end

  %i[debug info warn error].each do |level|
    define_method(level) do |payload|
      @entries << [level, payload]
    end
  end
end
