# frozen_string_literal: true

# The crate-payload reproducibility check: the compressed bytes of
# rust/payload.tar.zst depend on the zstd CLI version, so the contract is the
# DECOMPRESSED tar. Passes when the working payload is byte-identical to
# HEAD's, or when it differs only in zstd compression (same tar sha256).
# Fails when the tar content differs (the data changed — re-bake).
#
#   ruby tools/payload_check.rb

require "digest"
require "open3"
require "tmpdir"

ROOT = File.expand_path("..", __dir__)
PAYLOAD = File.join(ROOT, "rust", "payload.tar.zst")
GIT_PATH = "rust/payload.tar.zst"

def payload_decompressed_sha(bytes)
  Dir.mktmpdir("payload-check") do |dir|
    file = File.join(dir, "payload.zst")
    File.binwrite(file, bytes)
    out, status = Open3.capture2("zstd", "-dc", file)
    abort "payload_check: zstd -dc failed" unless status.success?

    Digest::SHA256.hexdigest(out)
  end
end

head, err, status = Open3.capture3("git", "-C", ROOT, "show", "HEAD:#{GIT_PATH}")
abort "payload_check: git show HEAD:#{GIT_PATH} failed: #{err.strip}" unless status.success?

head = head.force_encoding(Encoding::BINARY)
work = File.binread(PAYLOAD)
if head == work
  puts "payload check: byte-identical to HEAD"
  exit 0
end

if payload_decompressed_sha(head) == payload_decompressed_sha(work)
  puts "payload check: compressed bytes differ (zstd CLI version) but the tar is identical to HEAD"
  exit 0
end

abort "payload_check: rust/payload.tar.zst differs from HEAD — re-bake with ruby tools/bake_crate_payload.rb and commit"
