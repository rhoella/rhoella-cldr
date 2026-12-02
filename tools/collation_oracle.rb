# frozen_string_literal: true

# The oracle sweep (rhoella#27 build 1): generate a deterministic
# corpus, sort it with twitter_cldr 6.14 (the ORACLE — a throwaway
# bundle, the gem never re-enters the stack) and with the collation
# harness; the orders must agree. Run:
#
#   BUNDLE_GEMFILE=oracle.Gemfile bundle exec ruby tools/collation_oracle.rb

require "twitter_cldr"
require "json"
require_relative "collation_harness"

LOCALES = (ENV["ORACLE_LOCALES"] || "en,de,fr").split(",")
CORPUS_SIZE = (ENV["CORPUS_SIZE"] || "800").to_i
SEED = 20261201

# deterministic corpus: a representative alphabet covering ASCII, Latin
# accents, Greek, Cyrillic, CJK, Hangul, digits and punctuation
ALPHABET = ("a".."z").to_a + ("A".."Z").to_a + ("0".."9").to_a +
           %w[ä ö ü ß é è ê ñ å ø æ ç ü] +
           %w[α β γ δ Α Β Γ] +
           %w[а б в г А Б В] +
           %w[一 二 三 人 大] +
           %w[가 나 다] +
           %w[. , ; : ! ? " " ( ) § + - * / = < >] +
           [" "]

def corpus
  srand(SEED)
  base = (1..CORPUS_SIZE).map do
    n = 1 + rand(12)
    Array.new(n) { ALPHABET.sample }.join
  end
  # add the alphabet itself and identity-adjacent pairs (a vs A vs ä…)
  base + ALPHABET.flatten.uniq.map(&:to_s) +
    ALPHABET.combination(2).to_a.sample(80).map(&:join)
end

def oracle_collator(locale)
  TwitterCldr::Collation::Collator.new(locale.to_sym)
end

corpus_list = corpus
failures = []

LOCALES.each do |locale|
  oracle = oracle_collator(locale)
  oracle_sorted = oracle.sort(corpus_list.dup)
  File.write(File.join(File.expand_path("..", __dir__), ".collation-work",
                       "oracle-#{locale}.json"),
             JSON.pretty_generate(oracle_sorted))
  puts "oracle[#{locale}]: #{oracle_sorted.size} strings sorted (twitter_cldr 6.14)"
end
puts "ORACLE DUMP COMPLETE (locales: #{LOCALES.join(', ')})"
