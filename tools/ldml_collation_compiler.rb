# frozen_string_literal: true

# CLDR 49 LDML collation rule compiler (rhoella#38): parses
# common/collation/*.xml via Moxml, resolves [import ...] and subtag
# <defaultCollation> inheritance, and compiles LDML tailoring rules into
# compact sealed weight-delta tables over the DUCET root table.
#
# Tailored elements use 7-integer arrays [p, p_sub, s, s_sub, t, t_sub, v]
# where untailored root elements have p_sub = s_sub = t_sub = 0. This gives
# 65,279 tailoring slots between any two adjacent root weights (covering
# zh's ~21k pinyin/stroke entries in a single gap) while keeping untailored
# root sort keys 100% byte-identical.

require "moxml"
require "unicode_normalize/normalize"

module LdmlCollationCompiler
  # Disjoint letter-script primary weight ranges in DUCET (derived from
  # allkeys.txt, p >= 0x2380) plus Han implicit/tailored block.
  SCRIPT_PROPS = {
    "Latn" => "Latin", "Grek" => "Greek", "Cyrl" => "Cyrillic", "Armn" => "Armenian",
    "Geor" => "Georgian", "Hebr" => "Hebrew", "Arab" => "Arabic", "Deva" => "Devanagari",
    "Beng" => "Bengali", "Guru" => "Gurmukhi", "Gujr" => "Gujarati", "Orya" => "Oriya",
    "Taml" => "Tamil", "Telu" => "Telugu", "Knda" => "Kannada", "Mlym" => "Malayalam",
    "Sinh" => "Sinhala", "Thai" => "Thai", "Laoo" => "Lao", "Mymr" => "Myanmar",
    "Khmr" => "Khmer", "Hang" => "Hangul", "Kana" => "Katakana", "Hira" => "Hiragana",
    "Bopo" => "Bopomofo",
  }.freeze

  LETTER_SPACE_LO = 0x2380
  LETTER_SPACE_HI = 0xFBBF
  HANI_LO = 0xFAF9
  HANI_HI = 0xFBBF
  # The sub-weight ceiling: the 3-byte sort-key encoding form covers
  # weights up to 0x2FFFF (lead = 0xE000 + ((w - 0x10000) >> 8) must
  # stay <= 0xFFFF); zh stroke alone needs 110,763 slots at [last regular].
  MAX_SUB = 0x2FF00

  class Compiler
    def initialize(root_weights:, collation_dir:, assigned_ranges: [], parent_locales: {})
      @root = root_weights
      @collation_dir = collation_dir
      @assigned_ranges = assigned_ranges
      # CLDR parentLocale chain (child → parent, from cldr-core
      # supplemental/parentLocales.json): the inheritance a locale's
      # rules resolve through before subtag stripping (nb → no)
      @parent_locales = parent_locales
      @xml_cache = {}
      @script_ranges = compute_script_ranges(root_weights)
      @last_regular = compute_last_regular(root_weights)
      @last_primary_ignorable = compute_last_primary_ignorable(root_weights)
      @last_secondary_ignorable = compute_last_secondary_ignorable(root_weights)
    end

    # Resolve the default (or explicit) collation type and its raw <cr>
    # rule string for a BCP47 locale (e.g., "sv", "zh-Hant", "fr-CA",
    # "de-u-co-phonebk"). Returns [resolved_type, cr_text] or nil if root.
    def resolve_rules(locale, explicit_type = nil)
      base_locale = locale
      if explicit_type.nil? && locale =~ /\A(.+)-u-co-([a-z0-9]+)\z/i
        base_locale = Regexp.last_match(1)
        explicit_type = normalize_type(Regexp.last_match(2))
      end

      chain = xml_chain(base_locale)
      return nil if chain.empty?

      chosen_type = explicit_type
      if chosen_type.nil?
        chain.each do |doc|
          dc = doc.at_xpath("//defaultCollation")&.text&.strip
          if dc && !dc.empty?
            chosen_type = dc
            break
          end
        end
        chosen_type ||= "standard"
      end

      cr = find_cr_in_chain(chain, chosen_type)
      return nil if cr.nil? || cr.strip.empty?

      [chosen_type, cr]
    end

    # Compile a locale's rules into a compact tailoring payload Hash, or
    # nil if the rules produce no divergence from root.
    def compile(locale, explicit_type = nil)
      resolved = resolve_rules(locale, explicit_type)
      return nil unless resolved

      type, raw_cr = resolved
      expanded = expand_imports(raw_cr)

      state = {
        weights: {},
        prefixes: {},
        backwards_secondary: false,
        case_first: nil,
        alternate: nil,
        reorder: nil,
        suppress_contractions: [],
      }

      tokens = tokenize(expanded)
      apply_tokens(tokens, state)

      reorder_map = state[:reorder] ? build_reorder_map(state[:reorder]) : []

      payload = {
        "locale" => locale,
        "type" => type,
      }
      payload["backwards_secondary"] = true if state[:backwards_secondary]
      payload["case_first"] = state[:case_first] if state[:case_first]
      payload["alternate"] = state[:alternate] if state[:alternate]
      payload["reorder"] = state[:reorder] if state[:reorder] && !state[:reorder].empty?
      payload["reorder_map"] = reorder_map unless reorder_map.empty?
      unless state[:suppress_contractions].empty?
        payload["suppress_contractions"] = state[:suppress_contractions].uniq.sort
      end
      payload["weights"] = state[:weights] unless state[:weights].empty?
      payload["prefixes"] = state[:prefixes] unless state[:prefixes].empty?

      # Return nil if nothing diverges from root
      return nil if payload.keys == %w[locale type]

      payload
    end

    private

    def normalize_type(tag)
      case tag.downcase
      when "phonebk" then "phonebook"
      when "trad" then "traditional"
      when "dict" then "dictionary"
      when "gb2312" then "gb2312han"
      when "big5han" then "big5han"
      else tag.downcase
      end
    end

    def xml_doc(path)
      @xml_cache[path] ||= Moxml.new.parse(File.read(path))
    end

    # The XML files a locale's rules inherit through, nearest first: the
    # CLDR parentLocale chain (nb → no), then subtag stripping
    # (en-AU → en), ending at root (root.xml carries no tailorings —
    # the DUCET table IS the root).
    def xml_chain(locale)
      docs = []
      cur = locale.tr("_", "-")
      seen = {}
      until cur.nil? || cur.empty? || cur == "root" || seen[cur]
        seen[cur] = true
        cand = File.join(@collation_dir, "#{cur.tr('-', '_')}.xml")
        docs << xml_doc(cand) if File.file?(cand)
        parent = @parent_locales[cur]
        stripped = cur.include?("-") ? cur.sub(/-[^-]+\z/, "") : nil
        cur = if parent && parent != "root" && parent != "und"
                parent
              else
                stripped
              end
      end
      docs
    end

    def find_cr_in_chain(chain, type)
      chain.each do |doc|
        nodes = doc.xpath("//collation[not(@draft) and not(@alt)]")
        match = nodes.find { |n| n["type"] == type }
        next unless match

        cr = match.at_xpath("./cr")&.text
        return cr if cr && !cr.strip.empty?
      end
      nil
    end

    def expand_imports(cr_text, seen = {})
      cr_text.gsub(/\[import\s+([^\]]+)\]/) do
        spec = Regexp.last_match(1).strip
        next "" if seen[spec]

        seen = seen.merge(spec => true)
        if spec =~ /\A([a-zA-Z0-9_-]+)-u-co-([a-zA-Z0-9_-]+)\z/
          imp_loc = Regexp.last_match(1)
          imp_type = normalize_type(Regexp.last_match(2))
        else
          imp_loc = spec
          imp_type = "standard"
        end
        imp_loc = "root" if imp_loc == "und"
        imp = resolve_rules(imp_loc, imp_type)
        imp ? expand_imports(imp[1], seen) : ""
      end
    end

    # Tokenize LDML collation rule syntax into a flat stream of structured
    # tokens: [:directive, name, arg], [:reset, before_level, target],
    # [:rel, level, star, prefix, target, expansion].
    def tokenize(text)
      # Strip comments (# to EOL) outside single-quoted literals
      cleaned = strip_comments(text)
      tokens = []
      pos = 0
      len = cleaned.length

      while pos < len
        pos = skip_ws(cleaned, pos)
        break if pos >= len

        ch = cleaned[pos]
        if ch == "["
          close = read_bracket_expr(cleaned, pos)
          inner = cleaned[(pos + 1)...close].strip
          tokens << parse_directive(inner)
          pos = close + 1
        elsif ch == "&"
          pos += 1
          pos = skip_ws(cleaned, pos)
          before_level = nil
          if pos < len && cleaned[pos] == "["
            close = read_bracket_expr(cleaned, pos)
            inner = cleaned[(pos + 1)...close].strip
            if inner =~ /\Abefore\s+([123])\z/
              before_level = Regexp.last_match(1).to_i
              pos = skip_ws(cleaned, close + 1)
              target, pos = read_operand(cleaned, pos, stop_chars: "&<=[")
              tokens << [:reset, before_level, target]
            else
              # Logical position like &[last regular]
              tokens << [:reset, nil, :"logical:#{inner.downcase.gsub(/\s+/, '_')}"]
              pos = close + 1
            end
          else
            target, pos = read_operand(cleaned, pos, stop_chars: "&<=[")
            tokens << [:reset, nil, target]
          end
        elsif ch == "<" || ch == "="
          level, star, pos = read_operator(cleaned, pos)
          pos = skip_ws(cleaned, pos)
          if star
            raw_seq, pos = read_star_operand(cleaned, pos)
            tokens << [:rel_star, level, raw_seq]
          else
            prefix, target, expansion, pos = read_rel_operands(cleaned, pos)
            tokens << [:rel, level, prefix, target, expansion]
          end
        else
          # Unexpected stray character — advance safely
          pos += 1
        end
      end
      tokens
    end

    def strip_comments(text)
      out = +""
      in_quote = false
      i = 0
      len = text.length
      while i < len
        ch = text[i]
        if in_quote
          out << ch
          if ch == "'"
            if i + 1 < len && text[i + 1] == "'"
              out << "'"
              i += 1
            else
              in_quote = false
            end
          end
        elsif ch == "'"
          in_quote = true
          out << ch
        elsif ch == "#"
          i += 1 while i < len && text[i] != "\n"
          out << "\n" if i < len
        else
          out << ch
        end
        i += 1
      end
      out
    end

    def skip_ws(str, pos)
      len = str.length
      while pos < len
        cp = str[pos].ord
        if cp <= 0x20 || cp == 0x200E || cp == 0x200F || cp == 0xFEFF
          pos += 1
        else
          break
        end
      end
      pos
    end

    def read_bracket_expr(str, pos)
      depth = 0
      i = pos
      len = str.length
      while i < len
        ch = str[i]
        if ch == "\\"
          i += 2
          next
        elsif ch == "["
          depth += 1
        elsif ch == "]"
          depth -= 1
          return i if depth == 0
        end
        i += 1
      end
      len - 1
    end

    def parse_directive(inner)
      parts = inner.split(/\s+/, 2)
      [:directive, parts[0], parts[1].to_s.strip]
    end

    def read_operator(str, pos)
      if str[pos] == "="
        pos += 1
        star = str[pos] == "*"
        pos += 1 if star
        return [0, star, pos]
      end

      level = 0
      while pos < str.length && str[pos] == "<" && level < 4
        level += 1
        pos += 1
      end
      star = str[pos] == "*"
      pos += 1 if star
      [level, star, pos]
    end

    def read_operand(str, pos, stop_chars:)
      out = +""
      len = str.length
      while pos < len
        ch = str[pos]
        break if stop_chars.include?(ch)

        cp = ch.ord
        if cp <= 0x20 || cp == 0x200E || cp == 0x200F || cp == 0xFEFF
          pos += 1
          next
        end

        if ch == "'"
          pos += 1
          while pos < len
            if str[pos] == "'"
              if pos + 1 < len && str[pos + 1] == "'"
                out << "'"
                pos += 2
              else
                pos += 1
                break
              end
            elsif str[pos] == "\\"
              decoded, pos = read_escape(str, pos)
              out << decoded
            else
              out << str[pos]
              pos += 1
            end
          end
        elsif ch == "\\"
          decoded, pos = read_escape(str, pos)
          out << decoded
        else
          out << ch
          pos += 1
        end
      end
      [out, pos]
    end

    def read_rel_operands(str, pos)
      first, pos = read_operand(str, pos, stop_chars: "&<=[|/")
      prefix = nil
      target = first
      expansion = nil

      if pos < str.length && str[pos] == "|"
        prefix = target
        pos += 1
        target, pos = read_operand(str, pos, stop_chars: "&<=[/")
      end

      if pos < str.length && str[pos] == "/"
        pos += 1
        expansion, pos = read_operand(str, pos, stop_chars: "&<=[")
      end

      [prefix, target, expansion, pos]
    end

    # Read `<* ...` abbreviated string: each character (or range `a-z`) is
    # emitted as its own target string.
    def read_star_operand(str, pos)
      items = []
      len = str.length
      while pos < len
        ch = str[pos]
        break if "&<=[".include?(ch)

        cp = ch.ord
        if cp <= 0x20 || cp == 0x200E || cp == 0x200F || cp == 0xFEFF
          pos += 1
          next
        end

        if ch == "'"
          pos += 1
          while pos < len
            if str[pos] == "'"
              if pos + 1 < len && str[pos + 1] == "'"
                items << "'"
                pos += 2
              else
                pos += 1
                break
              end
            elsif str[pos] == "\\"
              decoded, pos = read_escape(str, pos)
              items << decoded
            else
              items << str[pos]
              pos += 1
            end
          end
        elsif ch == "\\"
          decoded, pos = read_escape(str, pos)
          items << decoded
        elsif ch == "-" && !items.empty? && pos + 1 < len && !"&<=[".include?(str[pos + 1])
          pos += 1
          end_ch = if str[pos] == "\\"
                     d, pos = read_escape(str, pos)
                     d
                   else
                     c = str[pos]
                     pos += 1
                     c
                   end
          start_cp = items.last.ord
          end_cp = end_ch.ord
          if end_cp > start_cp && (end_cp - start_cp) <= 0x1000
            ((start_cp + 1)..end_cp).each { |c| items << [c].pack("U") }
          else
            items << "-" << end_ch
          end
        else
          items << ch
          pos += 1
        end
      end
      [items, pos]
    end

    def read_escape(str, pos)
      # pos points at '\'
      return ["\\", pos + 1] if pos + 1 >= str.length

      nxt = str[pos + 1]
      if nxt == "u" && str[pos + 2, 4] =~ /\A[0-9A-Fa-f]{4}\z/
        [[str[pos + 2, 4].hex].pack("U"), pos + 6]
      elsif nxt == "U" && str[pos + 2, 8] =~ /\A[0-9A-Fa-f]{8}\z/
        [[str[pos + 2, 8].hex].pack("U"), pos + 10]
      else
        [nxt, pos + 2]
      end
    end

    # ------------------------------------------------------------------
    # Rule application: allocate tailored weights in [p, p_sub, s, s_sub,
    # t, t_sub, v] space over the root table.
    # ------------------------------------------------------------------
    def apply_tokens(tokens, state)
      current_els = nil
      before_mode = nil
      # Track per-anchor bump counters so repeated resets to the same
      # anchor stay strictly increasing without overwriting earlier items.
      p_cursors = Hash.new(0)
      s_cursors = Hash.new(0)
      t_cursors = Hash.new(0)

      tokens.each do |tok|
        case tok[0]
        when :directive
          apply_directive(tok[1], tok[2], state)
        when :reset
          before_mode = tok[1]
          current_els = resolve_anchor(tok[2], state)
          if before_mode && current_els && !current_els.empty?
            current_els = make_before_anchor(current_els, before_mode)
          end
        when :rel
          next unless current_els && !current_els.empty?

          _, level, prefix, target, expansion = tok
          next if target.nil? || target.empty?

          # A tertiary relation over a CASED target takes the DUCET case
          # marker as its base tertiary (upper/titlecase 0x08, lower
          # 0x02) instead of a sub-weight — the case bands are what
          # caseFirst ranks (ICU's order); caseless targets fall through
          # to the sub-weight bump.
          case_t = level == 3 ? cased_tertiary(target) : nil
          if case_t && current_els.any? { |e| e[4] != case_t }
            new_els = current_els.map(&:dup)
            idx = last_significant_index(new_els, 3)
            new_els[idx][4] = case_t
            new_els[idx][5] = 0
          else
            new_els = bump_elements(current_els, level, p_cursors, s_cursors, t_cursors)
          end
          stored_els = new_els
          if expansion && !expansion.empty?
            exp_els = lookup_string_elements(expansion, state)
            stored_els = new_els + exp_els
          end

          store_tailoring(prefix, target, stored_els, state)
          current_els = new_els
          before_mode = nil
        when :rel_star
          next unless current_els && !current_els.empty?

          _, level, items = tok
          items.each do |item|
            next if item.nil? || item.empty?

            new_els = bump_elements(current_els, level, p_cursors, s_cursors, t_cursors)
            store_tailoring(nil, item, new_els, state)
            current_els = new_els
          end
          before_mode = nil
        end
      end
    end

    def apply_directive(name, arg, state)
      case name
      when "backwards"
        state[:backwards_secondary] = (arg == "2")
      when "caseFirst"
        state[:case_first] = arg == "off" ? nil : arg
      when "alternate"
        state[:alternate] = arg == "non-ignorable" ? nil : arg
      when "reorder"
        scripts = arg.split
        state[:reorder] = scripts == ["others"] ? nil : scripts
      when "suppressContractions"
        # Parse UnicodeSet like [Ии]
        inner = arg.sub(/\A\[/, "").sub(/\]\z/, "")
        inner.each_char { |c| state[:suppress_contractions] << c.ord.to_s(16) }
      end
    end

    def resolve_anchor(target, state)
      if target.is_a?(Symbol)
        case target
        when :"logical:last_regular"
          [[@last_regular, 0, 0x0020, 0, 0x0002, 0, 0]]
        when :"logical:last_primary_ignorable"
          [[0, 0, @last_primary_ignorable, 0, 0x0002, 0, 0]]
        when :"logical:last_secondary_ignorable"
          [[0, 0, 0, 0, @last_secondary_ignorable, 0, 0]]
        when :"logical:last_tertiary_ignorable"
          [[0, 0, 0, 0, 0, 0, 0]]
        when :"logical:first_primary_ignorable"
          [[0, 0, 0x0020, 0, 0x0002, 0, 0]]
        else
          [[@last_regular, 0, 0x0020, 0, 0x0002, 0, 0]]
        end
      else
        lookup_string_elements(target, state)
      end
    end

    def lookup_string_elements(str, state)
      nfd_cps = str.unicode_normalize(:nfd).each_codepoint.to_a
      full_key = nfd_cps.map { |cp| cp.to_s(16) }.join(" ")
      if (tailored = state[:weights][full_key])
        return tailored.map(&:dup)
      end
      if (root_hit = @root[full_key])
        return root_hit.map { |el| [el["p"], 0, el["s"], 0, el["t"], 0, el["v"]] }
      end

      els = []
      i = 0
      while i < nfd_cps.length
        # Try longest contraction match from state then root
        matched = false
        [3, 2].each do |len|
          next if i + len > nfd_cps.length

          k = nfd_cps[i, len].map { |cp| cp.to_s(16) }.join(" ")
          if (t = state[:weights][k])
            els.concat(t.map(&:dup))
            i += len
            matched = true
            break
          elsif (r = @root[k])
            els.concat(r.map { |el| [el["p"], 0, el["s"], 0, el["t"], 0, el["v"]] })
            i += len
            matched = true
            break
          end
        end
        next if matched

        cp = nfd_cps[i]
        k = cp.to_s(16)
        if (t = state[:weights][k])
          els.concat(t.map(&:dup))
        elsif (r = @root[k])
          els.concat(r.map { |el| [el["p"], 0, el["s"], 0, el["t"], 0, el["v"]] })
        else
          els.concat(implicit_elements(cp))
        end
        i += 1
      end
      els
    end

    def make_before_anchor(els, level)
      out = els.map(&:dup)
      idx = last_significant_index(out, level)
      e = out[idx]
      case level
      when 1
        # Place strictly before (e[0], e[1]): step down base primary by 1
        # and enter the upper half of sub-space (0x8000..0xFEFF).
        if e[1] > 0
          e[1] = [e[1] - 1, 0].max
        else
          e[0] = [e[0] - 1, 1].max
          e[1] = 0x8000
        end
        e[2] = 0x0020; e[3] = 0; e[4] = 0x0002; e[5] = 0
      when 2
        if e[3] > 0
          e[3] = [e[3] - 1, 0].max
        else
          e[2] = [e[2] - 1, 1].max
          e[3] = 0x8000
        end
        e[4] = 0x0002; e[5] = 0
      when 3
        if e[5] > 0
          e[5] = [e[5] - 1, 0].max
        else
          e[4] = [e[4] - 1, 1].max
          e[5] = 0x8000
        end
      end
      out
    end

    def bump_elements(anchor_els, level, p_cursors, s_cursors, t_cursors)
      out = anchor_els.map(&:dup)
      return out if level == 0 # '=' identical

      idx = last_significant_index(out, level)
      e = out[idx]

      case level
      when 1
        key = [e[0], e[1] >= 0x8000 ? :before : :after]
        base_sub = e[1] >= 0x8000 ? [e[1], p_cursors[key]].max : [e[1], p_cursors[key]].max
        nxt = base_sub + 1
        if nxt > MAX_SUB
          raise "primary sub-weight overflow at p=0x#{e[0].to_s(16)} (#{nxt})"
        end

        p_cursors[key] = nxt
        e[1] = nxt
        e[2] = 0x0020
        e[3] = 0
        e[4] = 0x0002
        e[5] = 0
      when 2
        key = [e[0], e[1], e[2], e[3] >= 0x8000 ? :before : :after]
        nxt = [e[3], s_cursors[key]].max + 1
        s_cursors[key] = nxt
        e[3] = nxt
        e[4] = 0x0002
        e[5] = 0
      when 3, 4
        key = [e[0], e[1], e[2], e[3], e[4], e[5] >= 0x8000 ? :before : :after]
        nxt = [e[5], t_cursors[key]].max + 1
        t_cursors[key] = nxt
        e[5] = nxt
      end
      out
    end

    def last_significant_index(els, level)
      case level
      when 1
        els.rindex { |e| e[0] > 0 } || (els.length - 1)
      when 2
        els.rindex { |e| e[2] > 0 } || (els.length - 1)
      else
        els.rindex { |e| e[4] > 0 } || (els.length - 1)
      end
    end

    # The DUCET case marker for a cased string: 0x08 for uppercase and
    # titlecase, 0x02 for lowercase, nil for caseless.
    def cased_tertiary(str)
      if str == str.upcase && str != str.downcase
        0x08
      elsif str == str.downcase && str != str.upcase
        0x02
      end
    end

    def store_tailoring(prefix, target, els, state)
      target_key = target.unicode_normalize(:nfd).each_codepoint.map { |cp| cp.to_s(16) }.join(" ")
      if prefix && !prefix.empty?
        prefix_key = prefix.unicode_normalize(:nfd).each_codepoint.map { |cp| cp.to_s(16) }.join(" ")
        (state[:prefixes][target_key] ||= {})[prefix_key] = els
      else
        state[:weights][target_key] = els
      end
    end

    # ------------------------------------------------------------------
    # Script reordering: partition [LETTER_SPACE_LO..LETTER_SPACE_HI]
    # into disjoint contiguous blocks, permute the requested scripts to
    # the front, and pack them back into the exact same interval.
    # ------------------------------------------------------------------
    def compute_script_ranges(weights)
      script_ps = Hash.new { |h, k| h[k] = [] }
      weights.each do |k, els|
        next if k.include?(" ")

        cp = k.hex
        next if cp.between?(0xD800, 0xDFFF)

        ch = [cp].pack("U")
        next unless ch.match?(/\p{L}/)

        p0 = els.first["p"]
        next if p0 < LETTER_SPACE_LO || els.first["v"] == 1

        SCRIPT_PROPS.each do |tag, prop|
          if ch.match?(/\p{#{prop}}/)
            script_ps[tag] << p0
            break
          end
        end
      end
      script_ps["Kana"] = (script_ps["Kana"] + script_ps.delete("Hira").to_a).uniq

      ranges = {}
      script_ps.each do |tag, ps|
        next if ps.empty?

        ranges[tag] = [ps.min, ps.max]
      end
      ranges["Hani"] = [HANI_LO, HANI_HI]
      ranges
    end

    def build_reorder_map(scripts)
      # Collect known script blocks mentioned in `scripts` (preserving order)
      requested = scripts.select { |s| @script_ranges.key?(s) }.uniq
      return [] if requested.empty?

      # Partition [LETTER_SPACE_LO..LETTER_SPACE_HI] using the boundaries of
      # the requested scripts so every unmentioned gap stays in original order.
      req_blocks = requested.map { |tag| [@script_ranges[tag][0], @script_ranges[tag][1], tag] }
      sorted_req = req_blocks.sort_by { |lo, _, _| lo }

      all_blocks = []
      cursor = LETTER_SPACE_LO
      sorted_req.each do |lo, hi, tag|
        all_blocks << [cursor, lo - 1, nil] if lo > cursor
        all_blocks << [lo, hi, tag]
        cursor = hi + 1
      end
      all_blocks << [cursor, LETTER_SPACE_HI, nil] if cursor <= LETTER_SPACE_HI

      # New block order: requested scripts in requested order, then remaining blocks
      by_tag = {}
      all_blocks.each { |b| by_tag[b[2]] = b if b[2] }
      new_order = requested.map { |tag| by_tag[tag] } + all_blocks.select { |b| b[2].nil? }

      # Assign new contiguous primary starts and emit [lo, hi, delta] for moved blocks
      out = []
      dst = LETTER_SPACE_LO
      new_order.each do |lo, hi, _tag|
        delta = dst - lo
        out << [lo, hi, delta] unless delta == 0
        dst += (hi - lo + 1)
      end
      out.sort_by! { |lo, _, _| lo }
      out
    end

    def compute_last_regular(weights)
      weights.values.flatten.select { |el| el["v"] == 0 && el["p"] < 0xFB00 }.map { |el| el["p"] }.max
    end

    def compute_last_primary_ignorable(weights)
      weights.values.flatten.select { |el| el["p"] == 0 && el["s"] > 0 }.map { |el| el["s"] }.max || 0x0020
    end

    def compute_last_secondary_ignorable(weights)
      weights.values.flatten.select { |el| el["p"] == 0 && el["s"] == 0 && el["t"] > 0 }.map { |el| el["t"] }.max || 0x0002
    end

    def implicit_elements(cp)
      han_core = [[0x4E00, 0x9FFF], [0xF900, 0xFAFF]]
      han_other = [[0x3400, 0x4DBF], [0x20000, 0x2FA1F], [0x30000, 0x3134F], [0x31350, 0x323AF]]
      aaaa, bbbb = if cp.between?(0x17000, 0x18AFF) || cp.between?(0x18D00, 0x18D0F)
                     [0xFB00, (cp - 0x17000) | 0x8000]
                   elsif han_core.any? { |lo, hi| cp.between?(lo, hi) }
                     [0xFB40 + (cp >> 15), (cp & 0x7FFF) | 0x8000]
                   elsif han_other.any? { |lo, hi| cp.between?(lo, hi) }
                     [0xFB80 + (cp >> 15), (cp & 0x7FFF) | 0x8000]
                   else
                     [0xFBC0 + (cp >> 15), (cp & 0x7FFF) | 0x8000]
                   end
      [[aaaa, 0, 0x0020, 0, 0x0002, 0, 0], [bbbb, 0, 0, 0, 0, 0, 0]]
    end
  end
end
