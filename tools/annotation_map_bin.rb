# frozen_string_literal: true

# The baked annotation map (rhoella/rhoella#440): the binary form of
# annotations/<locale>.json and annotations-derived/<locale>.json, read
# by reference through an mmap in the Rust core (the JSON stays the
# source of truth and the fallback). All integers little-endian:
#
#   "RHAN" | u8 version=1 | u8[3] reserved
#   u32 release_len | release bytes
#   u32 locale_len | locale bytes
#   u32 entry_count
#   u32 key_offsets[entry_count + 1]     (offsets into key_blob)
#   u32 rec_offsets[entry_count + 1]     (offsets into rec_blob)
#   u32 key_blob_len | key_blob          (emoji UTF-8 bytes, sorted)
#   u32 rec_blob_len | rec_blob
#
# Each record: u8 field_count, then per field u8 field_id
# (0 = default, 1 = tts), u8 string_count, and per string u32 len |
# UTF-8 bytes.
module AnnotationMapBin
  MAGIC = "RHAN".b
  VERSION = 1
  FORMAT = "annotation-map-v1"
  FIELD_IDS = { "default" => 0, "tts" => 1 }.freeze

  module_function

  def build(release:, locale:, annotations:)
    keys = annotations.keys.sort_by { |key| key.b }
    key_offsets = [0]
    key_blob = +"".b
    rec_offsets = [0]
    rec_blob = +"".b
    keys.each do |emoji|
      kb = emoji.encode("UTF-8").b
      key_blob << kb
      key_offsets << key_blob.bytesize

      record = annotations[emoji]
      unknown = record.keys.reject { |field| FIELD_IDS.key?(field) }
      raise "unknown annotation field in #{locale}/#{emoji.inspect}: #{unknown.inspect}" unless unknown.empty?
      raise "too many fields in #{locale}/#{emoji.inspect}" if record.size > 255

      rec_blob << [record.size].pack("C")
      FIELD_IDS.each_key do |field|
        next unless record.key?(field)

        strings = record[field]
        raise "malformed annotation values for #{locale}/#{emoji.inspect}" if strings.size > 255
        rec_blob << [FIELD_IDS.fetch(field), strings.size].pack("CC")
        strings.each do |value|
          vb = value.encode("UTF-8").b
          rec_blob << [vb.bytesize].pack("V") << vb
        end
      end
      rec_offsets << rec_blob.bytesize
    end

    out = +"".b
    out << MAGIC << [VERSION, 0, 0, 0].pack("C4")
    rel = release.encode("UTF-8").b
    loc = locale.encode("UTF-8").b
    out << [rel.bytesize].pack("V") << rel
    out << [loc.bytesize].pack("V") << loc
    out << [keys.size].pack("V")
    out << key_offsets.pack("V*")
    out << rec_offsets.pack("V*")
    out << [key_blob.bytesize].pack("V") << key_blob
    out << [rec_blob.bytesize].pack("V") << rec_blob
    out
  end
end
