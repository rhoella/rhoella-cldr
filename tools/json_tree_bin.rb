# frozen_string_literal: true

# The baked JSON tree (rhoella/rhoella#440): the binary form of a nested
# CLDR artifact (units, display-names, currencies, time-zones,
# calendars, rbnf, subdivision-names), read by reference through an
# mmap in the Rust core — the JSON stays the source of truth and the
# fallback. All integers little-endian:
#
#   "RHJT" | u8 version=1 | u8[3] reserved
#   u32 release_len | release bytes
#   u32 string_count | u32[string_count + 1] string_offsets
#   u32 string_blob_len | string_blob
#   u32 int_count | i64[int_count]
#   u32 float_count | f64[float_count]
#   u32 entry_count | { u32 key_string, u32 value_node }[entry_count]
#   u32 node_count
#   Node[node_count]  each: u8 tag | u8[3] reserved | u32 a | u32 b
#
# Node tags: 0 null, 1 false, 2 true, 3 int (a = int table index),
# 4 float (a = float table index), 5 string (a = string index),
# 6 array (a = first child node, b = count; the children are the
# consecutive nodes a..a+b-1), 7 object (a = first entry, b = count; an
# entry's key is a string index and its value a node index). Node 0 is
# the root; keys keep the JSON document order, strings are deduplicated.
module JsonTreeBin
  MAGIC = "RHJT".b
  VERSION = 1
  FORMAT = "json-tree-v1"

  TAG_NULL = 0
  TAG_FALSE = 1
  TAG_TRUE = 2
  TAG_INT = 3
  TAG_FLOAT = 4
  TAG_STRING = 5
  TAG_ARRAY = 6
  TAG_OBJECT = 7

  module_function

  def build(release:, value:)
    string_index = {}
    string_list = []
    ints = []
    floats = []
    entries = []
    nodes = []

    intern = lambda do |str|
      bytes = str.encode("UTF-8").b
      idx = string_index[bytes]
      unless idx
        idx = string_list.size
        string_index[bytes] = idx
        string_list << bytes
      end
      idx
    end

    # A container reserves the slots of all its children before filling
    # any of them, so the children are consecutive node indices and the
    # descendants land after the block.
    fill = lambda do |slot, val|
      case val
      when nil then nodes[slot] = [TAG_NULL, 0, 0]
      when false then nodes[slot] = [TAG_FALSE, 0, 0]
      when true then nodes[slot] = [TAG_TRUE, 0, 0]
      when Integer
        raise "integer out of i64 range: #{val}" if val < -(2**63) || val > (2**63) - 1

        nodes[slot] = [TAG_INT, ints.size, 0]
        ints << val
      when Float
        nodes[slot] = [TAG_FLOAT, floats.size, 0]
        floats << val
      when String
        nodes[slot] = [TAG_STRING, intern.call(val), 0]
      when Array
        first = nodes.size
        kids = []
        val.each do |item|
          cidx = nodes.size
          nodes << nil
          kids << [cidx, item]
        end
        nodes[slot] = [TAG_ARRAY, first, val.size]
        kids.each { |cidx, item| fill.call(cidx, item) }
      when Hash
        first = entries.size
        kids = []
        val.each do |key, item|
          raise "object key must be a string, got #{key.class}" unless key.is_a?(String)

          cidx = nodes.size
          entries << [intern.call(key), cidx]
          nodes << nil
          kids << [cidx, item]
        end
        nodes[slot] = [TAG_OBJECT, first, val.size]
        kids.each { |cidx, item| fill.call(cidx, item) }
      else
        raise "unsupported JSON value class: #{val.class}"
      end
    end

    nodes << nil # root slot 0
    fill.call(0, value)

    out = +"".b
    out << MAGIC << [VERSION, 0, 0, 0].pack("C4")
    rel = release.encode("UTF-8").b
    out << [rel.bytesize].pack("V") << rel
    offsets = [0]
    blob = +"".b
    string_list.each do |sb|
      blob << sb
      offsets << blob.bytesize
    end
    out << [string_list.size].pack("V") << offsets.pack("V*")
    out << [blob.bytesize].pack("V") << blob
    out << [ints.size].pack("V") << ints.pack("q<*")
    out << [floats.size].pack("V") << floats.pack("E*")
    out << [entries.size].pack("V") << entries.flatten.pack("V*")
    out << [nodes.size].pack("V")
    nodes.each { |tag, a, b| out << [tag, 0, 0, 0, a, b].pack("C4V2") }
    out
  end

  # Decodes a binary back to the Ruby value (the round-trip check: the
  # encoder must reproduce the JSON source exactly).
  def decode(bytes)
    bytes = bytes.b
    raise "bad magic" unless bytes.byteslice(0, 4) == MAGIC
    raise "bad version" unless bytes.getbyte(4) == VERSION

    pos = 8
    rel_len = bytes.byteslice(pos, 4).unpack1("V")
    pos += 4 + rel_len
    string_count = bytes.byteslice(pos, 4).unpack1("V")
    pos += 4
    offsets = bytes.byteslice(pos, 4 * (string_count + 1)).unpack("V*")
    pos += 4 * (string_count + 1)
    blob_len = bytes.byteslice(pos, 4).unpack1("V")
    pos += 4
    blob = bytes.byteslice(pos, blob_len)
    pos += blob_len
    strings = Array.new(string_count) do |i|
      blob.byteslice(offsets[i], offsets[i + 1] - offsets[i]).force_encoding("UTF-8")
    end
    int_count = bytes.byteslice(pos, 4).unpack1("V")
    pos += 4
    ints = int_count.zero? ? [] : bytes.byteslice(pos, 8 * int_count).unpack("q<*")
    pos += 8 * int_count
    float_count = bytes.byteslice(pos, 4).unpack1("V")
    pos += 4
    floats = float_count.zero? ? [] : bytes.byteslice(pos, 8 * float_count).unpack("E*")
    pos += 8 * float_count
    entry_count = bytes.byteslice(pos, 4).unpack1("V")
    pos += 4
    entries = entry_count.zero? ? [] : bytes.byteslice(pos, 8 * entry_count).unpack("V*")
    pos += 8 * entry_count
    node_count = bytes.byteslice(pos, 4).unpack1("V")
    pos += 4
    nodes = Array.new(node_count) do |i|
      tag, _r1, _r2, _r3, a, b = bytes.byteslice(pos + i * 12, 12).unpack("C4V2")
      [tag, a, b]
    end
    raise "trailing bytes" unless pos + node_count * 12 == bytes.bytesize

    materialize = lambda do |idx|
      tag, a, b = nodes[idx]
      case tag
      when TAG_NULL then nil
      when TAG_FALSE then false
      when TAG_TRUE then true
      when TAG_INT then ints[a]
      when TAG_FLOAT then floats[a]
      when TAG_STRING then strings[a]
      when TAG_ARRAY then Array.new(b) { |i| materialize.call(a + i) }
      when TAG_OBJECT
        out = {}
        b.times do |i|
          key = strings[entries[(a + i) * 2]]
          out[key] = materialize.call(entries[((a + i) * 2) + 1])
        end
        out
      else
        raise "unknown node tag #{tag}"
      end
    end
    materialize.call(0)
  end
end
