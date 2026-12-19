# frozen_string_literal: true

require_relative "coverage"

module Renders
  # The variant map: each view, the branches it can take, and the pictures that drew each. Written from the tour's
  # counters, so it says what was drawn, not what someone remembers drawing.
  module Variants
    SHOWN = 3

    # The regions worth a line: a view's own functions and every branch in them. The closure a `VStack` or a
    # `ForEach` takes is structure rather than a choice, so it is left out unless nothing drew it.
    def self.listed(coverage)
      coverage.regions.select { |region| !region.entry || !region.drawn? || coverage.parent(region).nil? }
    end

    def self.markdown(coverage)
      listed = listed(coverage)
      gaps = coverage.gaps
      lines = ["# Variants", ""]
      lines << "Every branch of view code and the pictures that drew it, from the counters of one tour. " \
               "`bin/renders` writes this file; change a view or the tour, not the file."
      lines << ""
      lines << "#{count(listed.size, "variant")} in #{count(listed.map(&:owner).uniq.size, "view")}, " \
               "from #{count(coverage.captures.size, "picture")}. " \
               "#{gaps.empty? ? "Every one was drawn." : "#{count(gaps.size, "gap")}: marked **never drawn**."}"
      listed.group_by { |region| [region.file, region.owner] }.each do |(file, owner), regions|
        lines << "" << "## #{owner}" << "" << "`#{file}`" << ""
        regions.each do |region|
          depth = ancestors(coverage, region).count { |ancestor| listed.include?(ancestor) }
          lines << "#{"  " * depth}- #{region.line}: `#{region.code.delete("`")}` — #{drawn(region)}"
        end
      end
      lines.join("\n") + "\n"
    end

    def self.drawn(region)
      return "**never drawn**" unless region.drawn?
      return "as the app launches" if region.at_launch?

      names = region.drawn_by.first(SHOWN).map { |name| "`#{name}`" }.join(", ")
      more = region.drawn_by.size - SHOWN
      more.positive? ? "#{names} and #{more} more" : names
    end

    def self.ancestors(coverage, region)
      parent = coverage.parent(region)
      parent ? [parent] + ancestors(coverage, parent) : []
    end

    def self.count(number, noun, plural = "#{noun}s")
      "#{number} #{number == 1 ? noun : plural}"
    end
  end
end
