# frozen_string_literal: true

# The unit-conversion bake (rhoella/rhoella#445): the CLDR 49 unit
# conversion data from the CLDR repository's common/supplemental/units.xml
# — a supplemental that is NOT projected into cldr-json — sealed into
# the global data/unit-conversion.json:
#
#   * prefixes: the SI decimal (power10) and IEC binary (power2) unit
#     prefixes (kilo → k, 10^3; kibi → Ki, 2^10; ...)
#   * constants: the unitConstants table, each with its CLDR expression
#     and the EVALUATED exact value (decimal string)
#   * quantities / base_units: the unitQuantity table — quantity →
#     base unit (simple-quantity flag kept)
#   * units: the convertUnit table — source unit → base unit with the
#     factor and offset EVALUATED to decimal strings (CLDR expression
#     grammar: "*" binds more tightly than "/", e.g. 1/360*60*60 =
#     1/(360*60*60); a missing factor is 1, a missing offset is 0; the
#     raw expression is kept beside the value), the unit's systems
#     (si, metric, ussystem, uksystem, jpsystem, astronomical,
#     metric_adjacent, si_acceptable, person_age, prefixable) and the
#     one `special` conversion (beaufort — nonlinear: the engine must
#     apply the Beaufort scale, v(m/s) = 0.836 × B^(3/2)): conversion to
#     base is `value × factor + offset`, back `(base - offset) / factor`
#   * id_components: the unitIdComponents lists (prefix/suffix/power/
#     and/per tokens) for decomposing compound unit ids
#   * unit_aliases / usage_aliases: the deprecated unitAlias/usageAlias
#     replacement table
#
# The per-locale unit preference tables (category → usage → ranked
# units with geq thresholds) are the existing sibling artifact
# data/unit-preferences.json (bake_unit_preferences.rb); a conversion
# "honoring unit preferences" picks the target unit from there and
# converts with the tables here.
#
# Sources: common/supplemental/units.xml from the CLDR 49.1 common
# archive in the offline cache (see tools/cldr_common_source.rb).
# OFFLINE tooling like bake_cldr.rb: CI never re-bakes; it verifies the
# seal.
#
#   ruby tools/bake_unit_conversion.rb
#
# After EVERY bake: ruby tools/bake_delta.rb [previous-tag] — the
# machine-readable delta vs the previous release; CI fails when the
# committed delta.json is stale.

require "digest"
require "json"
require "moxml"
require_relative "cache_dir"
require_relative "cldr_common_source"

CLDR_RELEASE = ENV.fetch("CLDR_RELEASE", "49.1.0")

# --- the CLDR unit conversion expression evaluator --------------------------
#
# Grammar (UTS #35, unit conversion data): atoms are decimal numbers
# (with optional exponent) and unitConstant identifiers; "*" binds more
# tightly than "/", and "/" divides by the product of the following
# "*"-terms:
#
#   expr    := product ( "/" product )*
#   product := atom ( "*" atom )*
#
# Evaluated exactly as Rational.

class ExpressionError < StandardError; end

def parse_decimal(token)
  m = /\A(\d+)(?:\.(\d+))?(?:[Ee]([+-]?\d+))?\z/.match(token)
  raise ExpressionError, "malformed number #{token.inspect}" unless m

  int = m[1]
  frac = m[2].to_s
  exp = m[3].to_i
  mantissa = Rational("#{int}#{frac}".to_i, 10**frac.length)
  exp >= 0 ? mantissa * (10**exp) : mantissa / (10**-exp)
end

def tokenize_expression(expr)
  tokens = []
  pos = 0
  while pos < expr.length
    ch = expr[pos]
    if ch =~ /\s/
      pos += 1
    elsif ch == "*" || ch == "/"
      tokens << [ch, ch]
      pos += 1
    elsif ch =~ /[0-9]/
      m = /\A\d+(?:\.\d+)?(?:[Ee][+-]?\d+)?/.match(expr[pos..])
      tokens << [:number, m[0]]
      pos += m[0].length
    elsif ch =~ /[A-Za-z_]/
      m = /\A[A-Za-z_][A-Za-z0-9_]*/.match(expr[pos..])
      tokens << [:ident, m[0]]
      pos += m[0].length
    else
      raise ExpressionError, "unexpected character #{ch.inspect} in #{expr.inspect}"
    end
  end
  tokens
end

def evaluate_expression(expr, constants)
  tokens = tokenize_expression(expr)
  raise ExpressionError, "empty expression" if tokens.empty?

  pos = 0
  atom = lambda do
    token = tokens[pos]
    raise ExpressionError, "unexpected end of #{expr.inspect}" if token.nil?

    pos += 1
    case token[0]
    when :number then parse_decimal(token[1])
    when :ident
      value = constants[token[1]]
      raise ExpressionError, "unknown unit constant #{token[1].inspect} in #{expr.inspect}" if value.nil?

      value
    else
      raise ExpressionError, "unexpected #{token[1].inspect} in #{expr.inspect}"
    end
  end
  product = lambda do
    value = atom.call
    while tokens[pos] && tokens[pos][0] == "*"
      pos += 1
      value *= atom.call
    end
    value
  end

  result = product.call
  while tokens[pos] && tokens[pos][0] == "/"
    pos += 1
    divisor = product.call
    result /= divisor
  end
  raise ExpressionError, "trailing tokens in #{expr.inspect}" unless pos == tokens.length

  result
end

# A Rational as a decimal string: exact when the value terminates
# (denominator 2^a·5^b), else rounded half-even to `sig` significant
# digits.
def decimal_string(value, sig = 30)
  return "0" if value.zero?

  sign = value.negative? ? "-" : ""
  r = value.abs
  num = r.numerator
  den = r.denominator

  rest = den
  twos = 0
  fives = 0
  while (rest % 2).zero?
    rest /= 2
    twos += 1
  end
  while (rest % 5).zero?
    rest /= 5
    fives += 1
  end

  if rest == 1
    k = [twos, fives].max
    scaled = (num * (10**k)) / den
    return sign + place_decimal_point(scaled.to_s, k)
  end

  if num >= den
    digits = (num / den).to_s.length
    d10 = sig - digits
  else
    k = 0
    probe = num
    while probe < den
      probe *= 10
      k += 1
    end
    d10 = sig - 1 + k
  end

  if d10 >= 0
    rounded = Rational(num * (10**d10), den).round(half: :even)
    sign + place_decimal_point(rounded.to_i.to_s, d10)
  else
    div = 10**-d10
    rounded = Rational(num, den * div).round(half: :even)
    sign + (rounded.to_i * div).to_s
  end
end

def place_decimal_point(digits, frac_len)
  return digits if frac_len.zero?

  digits = digits.rjust(frac_len + 1, "0")
  int_part = digits[0...(digits.length - frac_len)]
  frac_part = digits[-frac_len..].sub(/0+\z/, "")
  frac_part.empty? ? int_part : "#{int_part}.#{frac_part}"
end

# --- parse units.xml --------------------------------------------------------

source = CldrCommonSource.read("common/supplemental/units.xml")
doc = Moxml.new.parse(source)

prefixes = {}
doc.xpath("//unitPrefixes/unitPrefix").each do |node|
  type = node["type"]
  raise "unitPrefix without type" if type.to_s.empty?

  entry = { "symbol" => node["symbol"] }
  if node["power10"]
    entry["power10"] = node["power10"].to_i
  elsif node["power2"]
    entry["power2"] = node["power2"].to_i
  else
    raise "unitPrefix #{type} carries neither power10 nor power2"
  end
  raise "duplicate unitPrefix #{type.inspect}" if prefixes.key?(type)

  prefixes[type] = entry
end
prefixes = prefixes.sort.to_h

constants = {}
constant_values = {}
doc.xpath("//unitConstants/unitConstant").each do |node|
  name = node["constant"]
  expr = node["value"].to_s.strip
  raise "unitConstant without constant/value" if name.to_s.empty? || expr.empty?
  raise "duplicate unitConstant #{name.inspect}" if constants.key?(name)

  value = evaluate_expression(expr, constant_values)
  constant_values[name] = value
  constants[name] = { "expression" => expr, "value" => decimal_string(value) }
end
constants = constants.sort.to_h

quantities = {}
base_units = {}
doc.xpath("//unitQuantities/unitQuantity").each do |node|
  base_unit = node["baseUnit"]
  quantity = node["quantity"]
  raise "unitQuantity without baseUnit/quantity" if base_unit.to_s.empty? || quantity.to_s.empty?
  raise "duplicate unitQuantity #{quantity.inspect}" if quantities.key?(quantity)
  raise "duplicate base unit #{base_unit.inspect}" if base_units.key?(base_unit)

  entry = { "base_unit" => base_unit }
  entry["simple"] = true if node["status"] == "simple"
  quantities[quantity] = entry
  base_units[base_unit] = quantity
end
quantities = quantities.sort.to_h
base_units = base_units.sort.to_h

units = {}
doc.xpath("//convertUnits/convertUnit").each do |node|
  name = node["source"]
  base_unit = node["baseUnit"]
  raise "convertUnit without source/baseUnit" if name.to_s.empty? || base_unit.to_s.empty?
  raise "duplicate convertUnit #{name.inspect}" if units.key?(name)

  entry = { "base_unit" => base_unit }
  factor_attr = node["factor"]
  offset_attr = node["offset"]
  special = node["special"]
  if special
    raise "convertUnit #{name} sets both special and factor/offset" if factor_attr || offset_attr

    entry["special"] = special
  else
    factor = factor_attr ? evaluate_expression(factor_attr.strip, constant_values) : Rational(1)
    entry["factor"] = decimal_string(factor)
    entry["factor_expression"] = factor_attr.strip if factor_attr
    if offset_attr
      offset = evaluate_expression(offset_attr.strip, constant_values)
      entry["offset"] = decimal_string(offset)
      entry["offset_expression"] = offset_attr.strip
    end
  end
  systems = node["systems"].to_s.split(/\s+/).reject(&:empty?)
  entry["systems"] = systems unless systems.empty?
  units[name] = entry
end
units = units.sort.to_h

id_components = {}
doc.xpath("//unitIdComponents/unitIdComponent").each do |node|
  type = node["type"]
  values = node["values"].to_s.split(/\s+/).reject(&:empty?)
  raise "unitIdComponent #{type.inspect} has no values" if type.to_s.empty? || values.empty?

  id_components[type] = values
end
id_components = id_components.sort.to_h

unit_aliases = {}
usage_aliases = {}
doc.xpath("//metadata/alias/unitAlias").each do |node|
  type = node["type"]
  raise "unitAlias without type/replacement" if type.to_s.empty? || node["replacement"].to_s.empty?

  unit_aliases[type] = { "replacement" => node["replacement"], "reason" => node["reason"] || "deprecated" }
end
doc.xpath("//metadata/alias/usageAlias").each do |node|
  type = node["type"]
  raise "usageAlias without type/replacement" if type.to_s.empty? || node["replacement"].to_s.empty?

  usage_aliases[type] = { "replacement" => node["replacement"], "reason" => node["reason"] || "deprecated" }
end

# Every quantity's base unit that also appears as a convertUnit source
# must convert to itself (a compound base unit such as
# meter-per-square-second is not a convertUnit source at all — its
# factors come from its components); and every unit's base unit must
# name a quantity.
quantities.each do |quantity, entry|
  base = entry["base_unit"]
  next unless units.key?(base)

  raise "quantity #{quantity} base unit #{base} does not convert to itself" unless units[base]["base_unit"] == base
end
units.each do |name, entry|
  base = entry["base_unit"]
  unless base_units.key?(base)
    raise "unit #{name} converts to base unit #{base}, which names no unitQuantity"
  end
end

payload = {
  "cldr_release" => CLDR_RELEASE,
  "unit_preferences_artifact" => "unit-preferences.json",
  "prefixes" => prefixes,
  "constants" => constants,
  "quantities" => quantities,
  "base_units" => base_units,
  "units" => units,
  "id_components" => id_components,
  "unit_aliases" => unit_aliases.sort.to_h,
  "usage_aliases" => usage_aliases.sort.to_h,
}

path = File.expand_path("data/unit-conversion.json", Dir.pwd)
File.write(path, JSON.generate(payload) << "\n")

pkg_manifest_path = File.expand_path("data/manifest.json", Dir.pwd)
pkg_manifest = JSON.parse(File.read(pkg_manifest_path))
pkg_manifest["artifacts"]["unit-conversion.json"] = {
  "sha256" => Digest::SHA256.file(path).hexdigest,
  "bytes" => File.size(path),
}
File.write(pkg_manifest_path, JSON.pretty_generate(pkg_manifest) << "\n")

puts "baked unit conversion: #{prefixes.size} prefixes, #{constants.size} constants, " \
     "#{quantities.size} quantities, #{units.size} units " \
     "(#{units.count { |_n, u| u['special'] }} special), #{unit_aliases.size} unit aliases, " \
     "#{usage_aliases.size} usage aliases (CLDR #{CLDR_RELEASE}; #{File.size(path)} bytes)"
