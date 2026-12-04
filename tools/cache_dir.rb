# frozen_string_literal: true

# Cross-platform managed cache directory for rhoella offline bake tools
# (CLDR archives, UCA allkeys/UnicodeData, CollationTest). Consumers
# never touch this cache — only offline bake scripts in tools/ do.
#
# Resolution order:
#   1. ENV["RHOELLA_CACHE_DIR"] (explicit unified override)
#   2. OS-native user cache directory:
#        - macOS:   $XDG_CACHE_HOME/rhoella or ~/Library/Caches/rhoella
#        - Windows: %LOCALAPPDATA%/rhoella/cache
#        - Linux:   ${XDG_CACHE_HOME:-~/.cache}/rhoella

require "rbconfig"

module RhoellaCache
  module_function

  def root
    return File.expand_path(ENV["RHOELLA_CACHE_DIR"]) unless ENV["RHOELLA_CACHE_DIR"].to_s.empty?

    host = RbConfig::CONFIG["host_os"].to_s.downcase
    if host.include?("darwin")
      base = ENV["XDG_CACHE_HOME"].to_s.empty? ? File.expand_path("~/Library/Caches") : ENV["XDG_CACHE_HOME"]
      File.join(base, "rhoella")
    elsif host.match?(/mswin|mingw|cygwin/)
      base = ENV["LOCALAPPDATA"].to_s.empty? ? File.expand_path("~/AppData/Local") : ENV["LOCALAPPDATA"]
      File.join(base, "rhoella", "cache")
    else
      base = ENV["XDG_CACHE_HOME"].to_s.empty? ? File.expand_path("~/.cache") : ENV["XDG_CACHE_HOME"]
      File.join(base, "rhoella")
    end
  end

  # Resolve a named bake cache subdir (e.g. "cldr", "collation"), honoring
  # an explicit env override or an already-populated legacy repo-local dir
  # before falling back to the unified cross-platform cache root.
  def subdir(name, env_var: nil, legacy_dir: nil)
    if env_var && !ENV[env_var].to_s.empty?
      return File.expand_path(ENV[env_var])
    end

    if legacy_dir
      local = File.expand_path(legacy_dir, Dir.pwd)
      return local if File.directory?(local) && !Dir.children(local).empty?
    end

    File.join(root, name)
  end
end
