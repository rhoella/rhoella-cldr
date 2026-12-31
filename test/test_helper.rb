# frozen_string_literal: true

# A tiny stdlib-only assertion harness for the Ruby-side tests (the
# rhoella-cldr repo carries no test dependency: tools are pure stdlib).
#
#   ruby test/test_subset_package.rb
#   ruby test/test_loader.rb

require "open3"
require "rbconfig"

module TestHelper
  REPO_ROOT = File.expand_path("..", __dir__)
  RUBY = RbConfig.ruby

  class << self
    attr_accessor :checks, :failures

    def check(name)
      TestHelper.checks += 1
      yield
      puts "ok    #{name}"
    rescue StandardError => e
      TestHelper.failures += 1
      puts "FAIL  #{name}: #{e.class}: #{e.message}"
      (e.backtrace || []).first(3).each { |line| puts "        #{line}" }
    end

    def finish!
      puts "#{checks} checks, #{failures} failures"
      exit(failures.zero? ? 0 : 1)
    end

    # Runs a repo tool as a subprocess from the repo root.
    def run_tool(script, *args)
      Open3.capture3(RUBY, File.join(REPO_ROOT, "tools", script), *args, chdir: REPO_ROOT)
    end
  end

  self.checks = 0
  self.failures = 0
end

def check(name, &block)
  TestHelper.check(name, &block)
end

def finish!
  TestHelper.finish!
end

def assert(cond, message = "assertion failed")
  raise message unless cond
end

def assert_equal(expected, actual, message = nil)
  return if expected == actual

  raise "#{message ? "#{message}: " : ''}expected #{expected.inspect}, got #{actual.inspect}"
end

def assert_match(pattern, text, message = nil)
  return if pattern.match?(text.to_s)

  raise "#{message ? "#{message}: " : ''}expected #{text.inspect} to match #{pattern.inspect}"
end
