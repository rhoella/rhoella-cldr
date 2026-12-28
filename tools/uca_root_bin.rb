# frozen_string_literal: true

# The baked UCA root (rhoella/rhoella#398): the binary form of
# collation/root.json, read by reference through an mmap in the Rust core
# (the JSON stays the source of truth and the fallback). The layout — all
# integers little-endian:
#
#   "RHCB" | u8 version=1 | u8[3] reserved
#   u32 uca_len | uca bytes | pad to 4
#   u32 single_count | u32 single_keys[] | u32 single_starts[count+1]
#   u32 multi_count | u32 multi_cps_total | u32 multi_key_cps[]
#       | u32 multi_key_starts[count+1] | u32 multi_starts[count+1]
#   u32 element_count | u32 elements[4*count]        (p, s, t, v)
#   u32 ccc_count | u32 ccc_keys[] | u8 ccc_values[] | pad to 4
#   u32 assigned_count | u32 assigned[2*count]       (lo, hi)
#
# single_keys (ascending) and single_starts index into the shared element
# array; the multi sequences are sorted lexicographically by code point
# sequence and their element slices continue the same array.
module UcaRootBin
  MAGIC = "RHCB".b
  VERSION = 1
  FORMAT = "uca-root-v1"

  module_function

  def build(payload)
    singles = []
    multis = []
    payload["weights"].each do |key, els|
      cps = key.split(" ").map { |h| h.to_i(16) }
      (cps.length == 1 ? singles : multis) << [cps, els]
    end
    singles.sort_by! { |cps, _| cps[0] }
    multis.sort_by! { |cps, _| cps }

    elements = []
    single_starts = []
    singles.each do |_, els|
      single_starts << elements.length
      els.each { |e| elements << e }
    end
    single_starts << elements.length

    key_cps = []
    key_starts = []
    multi_starts = []
    multis.each do |cps, els|
      key_starts << key_cps.length
      key_cps.concat(cps)
      multi_starts << elements.length
      els.each { |e| elements << e }
    end
    key_starts << key_cps.length
    multi_starts << elements.length

    buf = +"".b
    buf << MAGIC
    buf << [VERSION, 0, 0, 0].pack("C4")
    uca = payload["uca_version"].to_s.b
    buf << [uca.bytesize].pack("V") << uca
    pad4(buf)
    buf << [singles.length].pack("V")
    singles.each { |cps, _| buf << [cps[0]].pack("V") }
    single_starts.each { |s| buf << [s].pack("V") }
    buf << [multis.length].pack("V")
    buf << [key_cps.length].pack("V")
    key_cps.each { |cp| buf << [cp].pack("V") }
    key_starts.each { |s| buf << [s].pack("V") }
    multi_starts.each { |s| buf << [s].pack("V") }
    buf << [elements.length].pack("V")
    elements.each { |e| buf << [e["p"], e["s"], e["t"], e["v"]].pack("V4") }
    ccc = payload["combining_classes"].map { |k, v| [k.to_i(16), v.to_i] }.sort_by(&:first)
    buf << [ccc.length].pack("V")
    ccc.each { |cp, _| buf << [cp].pack("V") }
    ccc.each { |_, v| buf << [v].pack("C") }
    pad4(buf)
    assigned = payload["assigned_ranges"].sort_by { |lo, _| lo }
    buf << [assigned.length].pack("V")
    assigned.each { |lo, hi| buf << [lo, hi].pack("V2") }
    buf
  end

  def pad4(buf)
    buf << ("\0" * ((4 - (buf.bytesize % 4)) % 4))
  end
  private_class_method :pad4
end
