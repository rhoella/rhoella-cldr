# frozen_string_literal: true

# The crate payload bake: packs the sealed data/ tree into
# rust/payload.tar.zst — the deterministic tar.gz-style payload the
# rhoella-cldr Rust crate embeds (via build.rs), compressed with zstd
# so the published crate stays under crates.io's 10 MiB upload cap
# (the raw data/ tree is ~80 MiB).
#
#   ruby tools/bake_crate_payload.rb
#
# Deterministic: files sorted, mtime fixed, uid/gid 0, no uname/gname.
# Requires the zstd CLI on PATH.

require "rubygems/package"
require "zlib"
require "open3"

ROOT = File.expand_path("..", __dir__)
DATA = File.join(ROOT, "data")
OUT = File.join(ROOT, "rust", "payload.tar.zst")
MTIME = Time.at(1_153_699_200).utc # 2006-07-24, the release-archive mtime

names = []
Dir.glob(File.join(DATA, "**", "*")).each do |path|
  next unless File.file?(path)
  # Baked annotation binaries (rhoella/rhoella#440) are mmap forms for
  # directory packages: the crate embeds the JSON artifacts only, and
  # the 155 binaries would push the payload past the 10 MiB upload cap.
  next if path.end_with?(".bin") && (path.include?("/annotations/") || path.include?("/annotations-derived/"))

  names << path
end
names.sort!

tar_path = File.join(ROOT, "rust", "payload.tar")
File.open(tar_path, "wb") do |file|
  Gem::Package::TarWriter.new(file) do |writer|
    names.each do |path|
      rel = path.delete_prefix(File.join(ROOT, "data") + "/")
      stat = File.stat(path)
      writer.add_file_simple("data/#{rel}", stat.mode & 0o7777, stat.size) do |io|
        io.write(File.binread(path))
      end
    end
  end
end
# Fix the mtime in a post-pass: TarWriter stamps Time.now — reset each
# header's mtime field to MTIME so the payload is reproducible.
raw = File.binread(tar_path)
offset = 0
while offset + 512 <= raw.bytesize
  name = raw.byteslice(offset, 100).delete("\0")
  break if name.empty?

  raw[offset + 136, 12] = format("%011o\0", MTIME.to_i)
  # Recompute the header checksum: the sum of the 512 header bytes with
  # the checksum field treated as spaces.
  raw[offset + 148, 8] = " " * 8
  sum = raw.byteslice(offset, 512).bytes.sum
  raw[offset + 148, 8] = format("%06o\0 ", sum)
  size = raw.byteslice(offset + 124, 12).delete("\0").to_i(8)
  offset += 512 + ((size + 511) / 512) * 512
end
File.binwrite(tar_path, raw)

stdout, stderr, status = Open3.capture3("zstd", "-19", "-q", "-c", tar_path)
raise "zstd failed: #{stderr}" unless status.success?

File.binwrite(OUT, stdout)
File.delete(tar_path)
puts "baked crate payload: #{names.size} files, #{File.size(OUT)} bytes (zstd -19)"
