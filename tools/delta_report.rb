# frozen_string_literal: true

# Render the bake delta (data/delta.json) as the release-notes section
# (rhoella#33). The tag-triggered release-delta workflow appends this
# to the GitHub Release; humans may also run it by hand.
#
#   ruby tools/delta_report.rb

require "json"

DATA = File.expand_path("../data", __dir__)
delta = JSON.parse(File.read(File.join(DATA, "delta.json")))

locales = delta["locales"]
artifacts = delta["artifacts"]

puts "## Data delta vs #{delta['from']}"
puts
if locales["added"].empty? && locales["removed"].empty?
  puts "- Locales: no change (#{delta.dig('to') ? 'the baked set is unchanged' : 'unchanged'})."
else
  puts "- Locales added: #{locales['added'].join(', ')}" unless locales["added"].empty?
  puts "- Locales removed: #{locales['removed'].join(', ')}" unless locales["removed"].empty?
end
puts "- Artifacts added: #{artifacts['added'].join(', ')}" unless artifacts["added"].empty?
puts "- Artifacts removed: #{artifacts['removed'].join(', ')}" unless artifacts["removed"].empty?
unless artifacts["changed"].empty?
  puts "- Artifacts changed (content): #{artifacts['changed'].join(', ')}"
end
puts
puts "_Data releases are behaviour releases: a changed baked set changes " \
     "consumer fallback behaviour (rhoella#33). The machine-readable delta " \
     "ships in the package as `delta.json` — assert your fallback " \
     "assumptions against it in specs._"
