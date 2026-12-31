# frozen_string_literal: true

# Structural validation of every sealed artifact against the JSON
# Schemas in schemas/ (JSON Schema draft 2020-12; stdlib-only validator —
# no gem dependency, like the rest of tools/).
#
#   ruby tools/schema_check.rb     # verify_cldr.rb embeds the same check
#
# One schema per artifact family: schemas/<family>.schema.json validates
# <family>/<locale>.json and <family>.json; manifest.schema.json and
# delta.schema.json validate the top-level seal and delta;
# family-manifest.schema.json validates every <family>/manifest.json;
# collation-root.schema.json validates collation/root.json;
# cldr-common.schema.json carries the shared $defs.

require "json"

module SchemaCheck
  SCHEMA_DIR = File.expand_path("../schemas", __dir__)
  COMMON = "cldr-common.schema.json"

  def self.schema_file_for(path)
    return "manifest.schema.json" if path == "manifest.json"
    return "delta.schema.json" if path == "delta.json"
    return "family-manifest.schema.json" if %r{\A[^/]+/manifest\.json\z}.match?(path)
    return "collation-root.schema.json" if path == "collation/root.json"

    if path.include?("/")
      "#{path.split('/').first}.schema.json"
    else
      "#{path.delete_suffix('.json')}.schema.json"
    end
  end

  def self.json_type(value)
    case value
    when Hash then "object"
    when Array then "array"
    when String then "string"
    when Integer then "integer"
    when Float then "number"
    when true, false then "boolean"
    when nil then "null"
    end
  end

  def self.type_ok?(value, type)
    case type
    when "object" then value.is_a?(Hash)
    when "array" then value.is_a?(Array)
    when "string" then value.is_a?(String)
    when "integer" then value.is_a?(Integer)
    when "number" then value.is_a?(Numeric)
    when "boolean" then value == true || value == false
    when "null" then value.nil?
    else false
    end
  end

  # A JSON Schema draft 2020-12 validator covering the keywords the
  # schemas use: type, const, enum, $ref (local #/$defs/... and
  # file-relative refs), required, properties, patternProperties,
  # additionalProperties, propertyNames, minProperties, maxProperties,
  # items, minItems, maxItems, minimum, maximum, minLength, maxLength,
  # pattern, anyOf, oneOf, allOf, not.
  class Validator
    def initialize(schema_dir)
      @dir = schema_dir
      @docs = {}
      @regexes = {}
      @refs = {}
    end

    def regex(pattern)
      @regexes[pattern] ||= Regexp.new(pattern)
    end

    def doc(file)
      @docs[file] ||= JSON.parse(File.read(File.join(@dir, file)))
    end

    # Returns an array of [pointer, message] pairs.
    def check(instance, schema_file)
      errors = []
      validate(instance, doc(schema_file), schema_file, "", errors)
      errors
    end

    private

    def validate(instance, schema, file, pointer, errors)
      return if schema == true
      if schema == false
        errors << [pointer, "no value is allowed here"]
        return
      end

      if schema.key?("$ref")
        ref_file, target = resolve_cached(schema["$ref"], file)
        validate(instance, target, ref_file, pointer, errors)
        return
      end

      type_guard(instance, schema, pointer, errors) or return
      check_scalar(instance, schema, pointer, errors)
      check_combinators(instance, schema, file, pointer, errors)
      check_object(instance, schema, file, pointer, errors) if instance.is_a?(Hash)
      check_array(instance, schema, file, pointer, errors) if instance.is_a?(Array)
    end

    def type_guard(instance, schema, pointer, errors)
      types = schema["type"]
      return true if types.nil?
      return true if types.is_a?(String) ? SchemaCheck.type_ok?(instance, types) : types.any? { |t| SchemaCheck.type_ok?(instance, t) }

      expected = types.is_a?(String) ? types : types.join(" | ")
      errors << [pointer, "expected #{expected}, got #{SchemaCheck.json_type(instance)}"]
      false
    end

    def check_scalar(instance, schema, pointer, errors)
      if schema.key?("const") && instance != schema["const"]
        errors << [pointer, "expected the constant #{schema['const'].inspect}, got #{instance.inspect[0, 80]}"]
      end
      if schema.key?("enum") && !schema["enum"].include?(instance)
        errors << [pointer, "#{instance.inspect[0, 80]} is not one of #{schema['enum'].inspect[0, 160]}"]
      end
      if instance.is_a?(Numeric)
        errors << [pointer, "is below the minimum #{schema['minimum']}"] if schema.key?("minimum") && instance < schema["minimum"]
        errors << [pointer, "is above the maximum #{schema['maximum']}"] if schema.key?("maximum") && instance > schema["maximum"]
      end
      return unless instance.is_a?(String)

      errors << [pointer, "is shorter than #{schema['minLength']}"] if schema.key?("minLength") && instance.length < schema["minLength"]
      errors << [pointer, "is longer than #{schema['maxLength']}"] if schema.key?("maxLength") && instance.length > schema["maxLength"]
      if schema.key?("pattern") && !regex(schema["pattern"]).match?(instance)
        errors << [pointer, "#{instance.inspect[0, 80]} does not match #{schema['pattern'].inspect}"]
      end
    end

    def check_combinators(instance, schema, file, pointer, errors)
      if schema.key?("allOf")
        schema["allOf"].each { |sub| validate(instance, sub, file, pointer, errors) }
      end
      if schema.key?("anyOf")
        unless any_match?(instance, schema["anyOf"], file)
          errors << [pointer, "matches none of the #{schema['anyOf'].size} allowed shapes #{closest_note(instance, schema['anyOf'], file)}"]
        end
      end
      if schema.key?("oneOf")
        matches = schema["oneOf"].count { |sub| sub_errors(instance, sub, file).empty? }
        unless matches == 1
          errors << [pointer,
                     matches.zero? ? "matches none of the #{schema['oneOf'].size} allowed shapes #{closest_note(instance, schema['oneOf'], file)}" : "matches #{matches} of the #{schema['oneOf'].size} mutually exclusive shapes"]
        end
      end
      return unless schema.key?("not")

      errors << [pointer, "matches a forbidden shape"] if sub_errors(instance, schema["not"], file).empty?
    end

    def check_object(instance, schema, file, pointer, errors)
      Array(schema["required"]).each do |key|
        errors << [pointer, "missing required property #{key.inspect}"] unless instance.key?(key)
      end
      if schema.key?("minProperties") && instance.size < schema["minProperties"]
        errors << [pointer, "has #{instance.size} properties, needs at least #{schema['minProperties']}"]
      end
      if schema.key?("maxProperties") && instance.size > schema["maxProperties"]
        errors << [pointer, "has #{instance.size} properties, allows at most #{schema['maxProperties']}"]
      end

      props = schema["properties"] || {}
      pats = schema["patternProperties"] || {}
      schema.key?("propertyNames") && instance.each_key do |key|
        validate(key, schema["propertyNames"], file, "#{pointer}/#{escape(key)}", errors)
      end

      instance.each do |key, value|
        if props.key?(key)
          validate(value, props[key], file, "#{pointer}/#{escape(key)}", errors)
        end
        pats.each do |pattern, sub|
          next unless regex(pattern).match?(key)

          validate(value, sub, file, "#{pointer}/#{escape(key)}", errors)
        end
      end

      return unless schema.key?("additionalProperties")

      extra = schema["additionalProperties"]
      instance.each do |key, value|
        next if props.key?(key)
        next if pats.any? { |pattern, _| regex(pattern).match?(key) }

        if extra == false
          errors << [pointer, "unexpected property #{key.inspect}"]
        elsif extra.is_a?(Hash)
          validate(value, extra, file, "#{pointer}/#{escape(key)}", errors)
        end
      end
    end

    def check_array(instance, schema, file, pointer, errors)
      if schema.key?("minItems") && instance.size < schema["minItems"]
        errors << [pointer, "has #{instance.size} items, needs at least #{schema['minItems']}"]
      end
      if schema.key?("maxItems") && instance.size > schema["maxItems"]
        errors << [pointer, "has #{instance.size} items, allows at most #{schema['maxItems']}"]
      end
      items = schema["items"]
      return unless items

      instance.each_with_index do |value, i|
        validate(value, items, file, "#{pointer}/#{i}", errors)
      end
    end

    def any_match?(instance, subs, file)
      subs.any? { |sub| sub_errors(instance, sub, file).empty? }
    end

    def closest_note(instance, subs, file)
      best = subs.map { |sub| sub_errors(instance, sub, file) }.min_by(&:size)
      return "" if best.nil? || best.empty?

      first = best.first
      " (closest: #{first[1]} at #{first[0].empty? ? '/' : first[0]})"
    end

    def sub_errors(instance, sub, file)
      errs = []
      validate(instance, sub, file, "", errs)
      errs
    end

    def resolve_cached(ref, current_file)
      @refs[[current_file, ref]] ||= begin
        ref_file, fragment = resolve_ref(ref, current_file)
        [ref_file, lookup(fragment, ref_file, ref)]
      end
    end

    def resolve_ref(ref, current_file)
      return [current_file, ref[1..]] if ref.start_with?("#")

      file, fragment = ref.split("#", 2)
      [file, fragment ? "##{fragment}" : "#"]
    end

    def lookup(fragment, file, ref)
      tokens = fragment.sub(/\A#/, "").split("/").reject(&:empty?).map { |t| t.gsub("~1", "/").gsub("~0", "~") }
      node = doc(file)
      tokens.each do |token|
        node = node.is_a?(Hash) ? node[token] : nil
        raise KeyError, "unresolvable $ref #{ref.inspect} in #{file}" if node.nil?
      end
      node
    end

    def escape(key)
      key.to_s.gsub("~", "~0").gsub("/", "~1")
    end
  end

  # Validate every sealed artifact (plus manifest.json and delta.json)
  # against its family schema. Returns failure strings; empty on success.
  # strict_families: the full-package gate (every family schema in
  # schemas/ must be referenced by a sealed artifact); a subset package
  # carries only some families, so its verification passes false.
  def self.run(data_dir, schema_dir = SCHEMA_DIR, strict_families: true)
    failures = []
    validator = Validator.new(schema_dir)
    manifest = JSON.parse(File.read(File.join(data_dir, "manifest.json")))

    validate_one(validator, manifest, "manifest.json", "manifest.schema.json", failures)

    delta_path = File.join(data_dir, "delta.json")
    if File.file?(delta_path)
      validate_one(validator, JSON.parse(File.read(delta_path)), "delta.json", "delta.schema.json", failures)
    end

    used = ["manifest.schema.json", "delta.schema.json"]
    manifest.fetch("artifacts").each_key do |path|
      schema_file = schema_file_for(path)
      used << schema_file
      full = File.join(data_dir, path)
      next unless File.file?(full)

      begin
        instance = JSON.parse(File.read(full))
      rescue JSON::ParserError => e
        failures << "#{path}: malformed JSON: #{e.message}"
        next
      end
      validate_one(validator, instance, path, schema_file, failures)
    end

    if strict_families
      (Dir.glob("*.schema.json", base: schema_dir) - used.uniq - [COMMON]).each do |unused|
        failures << "schemas/#{unused} is not referenced by any artifact family"
      end
    end

    failures
  end

  def self.validate_one(validator, instance, label, schema_file, failures)
    validator.check(instance, schema_file).each do |pointer, message|
      failures << "#{label} #{pointer.empty? ? '/' : pointer}: #{message}"
    end
  rescue Errno::ENOENT
    failures << "#{label}: no schema schemas/#{schema_file}"
  end
end

if $PROGRAM_NAME == __FILE__
  data_dir = File.expand_path("../data", __dir__)
  problems = SchemaCheck.run(data_dir)
  if problems.empty?
    manifest = JSON.parse(File.read(File.join(data_dir, "manifest.json")))
    families = manifest["artifacts"].keys.map { |k| SchemaCheck.schema_file_for(k) }.uniq
    warn "schema: #{manifest['artifacts'].size} artifacts validate against #{families.size} family schemas " \
         "(CLDR #{manifest['cldr_release']})"
  else
    warn "schema FAILED — #{problems.size} problem(s):"
    problems.first(200).each { |problem| warn "  - #{problem}" }
    warn "  ... and #{problems.size - 200} more" if problems.size > 200
    exit 1
  end
end
