# frozen_string_literal: true

require "fileutils"
require "json"
require_relative "screens"
require_relative "coverage"
require_relative "variants"

module Renders
  # What one run of bin/renders has to say, written into the renders folder beside head/ and base/:
  #
  #   renders.json   every screen with its answer and where its pictures are, every gap, every variant
  #   summary.md     the lists, for the PR comment
  #   variants.md    the variant map
  #   report/        report.md and the pictures it shows, for the pull request artifact (only against a base)
  #
  # The run is complete when the tour finished and its pictures drew every branch of view code. When it isn't, the
  # report still says everything it can, and says first that "no change" can't be trusted.
  class Report
    # A pull request artifact takes this many pictures. Past it, the report names the file instead.
    PICTURES = 50

    # `error` is why the run can't be trusted at all, as a sentence; nil when the tour finished and was counted.
    attr_reader :screens, :coverage, :error

    # `directory` is the renders folder; `root`, the checkout the app was built from; `against`, what base/ was
    # drawn from, if anything.
    def initialize(directory, root:, against: nil)
      @directory = directory
      @against = against
      exports = Dir.glob(File.join(directory, "coverage", "*.json")).sort.map do |path|
        [File.basename(path, ".json").sub(/\A\d+-/, ""), path]
      end
      pictures = Screens.names(File.join(directory, "head"))
      unless exports.empty?
        @coverage = Coverage.new(exports, pictures: pictures, root: root, views: Coverage.view_files(root))
      end
      @screens = Screens.sort(directory, order: exports.map(&:first))
      @error = stopped("head", "The tour stopped early, so screens after that point have no picture") ||
               stopped("base", "The base's tour stopped early, so screens after that point only look new")
      @error ||= "No counters were saved, so nothing says what the pictures drew." unless coverage
      # A checkout the counters don't name (built somewhere else, or reached through a link) would match nothing
      # and pass with nothing checked.
      @error ||= "The counters name no view code under #{root}." if coverage && coverage.regions.empty?
    end

    def gaps
      coverage ? coverage.gaps : []
    end

    def complete?
      error.nil? && gaps.empty?
    end

    def write
      File.write(File.join(@directory, "renders.json"), JSON.pretty_generate(to_h) + "\n")
      File.write(File.join(@directory, "summary.md"), summary)
      File.write(File.join(@directory, "variants.md"), Variants.markdown(coverage)) if coverage
      write_report if @against
    end

    def to_h
      {
        "against" => @against, "complete" => complete?, "error" => error,
        "screens" => screens.map do |screen|
          {
            "name" => screen.name, "answer" => screen.answer, "head" => screen.head, "base" => screen.base,
            "difference" => screen.difference && screen.difference.to_h
          }
        end,
        "gaps" => gaps.map { |gap| gap.to_h.merge("why" => gap.why) },
        "variants" => coverage ? coverage.regions.map(&:to_h) : []
      }
    end

    # The lists, short enough for a PR comment: every screen named under its answer.
    def summary
      lines = ["**#{heading}**: #{tally}", ""]
      if @against
        Screens::ANSWERS.each { |answer| lines << "- #{answer.capitalize}: #{names(answered(answer))}" }
        unless answered("no change").size == screens.size
          lines << "" << "Look at every changed, new and removed one: a change nobody meant is a regression."
        end
      else
        lines << names(screens)
      end
      lines.concat(["", *warning.map { |line| "> #{line}".rstrip }]) unless complete?
      lines.join("\n") + "\n"
    end

    # The report a person reads on the PR: every screen's picture under its answer.
    def markdown(pictures)
      lines = ["# #{heading}", "", "**#{tally}**", ""]
      lines.concat([*warning.map { |line| "> #{line}".rstrip }, ""]) unless complete?
      Screens::ANSWERS.each do |answer|
        answered = answered(answer)
        lines << "## #{answer.capitalize} (#{answered.size})" << ""
        lines << "None." << "" if answered.empty?
        answered.each { |screen| lines.concat(section(screen, pictures)) }
      end
      lines.join("\n")
    end

    # What a failing run prints: each gap as `file:line: code`, and with `annotations`, in the form GitHub Actions
    # turns into a note on that line of the PR's diff.
    def complaints(annotations: false)
      lines = [error].compact
      gaps.each do |gap|
        lines << "#{gap}: `#{gap.code}` #{gap.why}"
        next unless annotations

        lines << "::error file=#{gap.file},line=#{gap.line},title=No picture draws this::#{gap.why}. " \
                 "Add a step to the tour in Fragments/Snapshot.swift that reaches it, and a picture of it."
      end
      lines
    end

    private

    # What a tour that failed left in its folder, said as `saying`; nil when it finished.
    def stopped(side, saying)
      log = File.join(@directory, side, "error.txt")
      "#{saying}: #{File.read(log, encoding: "UTF-8").strip}" if File.exist?(log)
    end

    def heading
      @against ? "Renders against `#{@against}`" : "Renders"
    end

    def tally
      unless @against
        return "#{Variants.count(screens.size, "screen")}, nothing to compare #{screens.size == 1 ? "it" : "them"} with"
      end

      Screens::ANSWERS.map { |answer| "#{answered(answer).size} #{answer}" }.join(" · ")
    end

    def answered(answer)
      screens.select { |screen| screen.answer == answer }
    end

    def names(screens)
      screens.empty? ? "none" : screens.map { |screen| "`#{screen.name}`" }.join(" ")
    end

    # Why the lists above can't be taken as the whole truth, as the lines of a GitHub alert.
    def warning
      lines = ["[!WARNING]", "**“No change” is incomplete.**"]
      lines << error if error
      unless gaps.empty?
        lines << "#{Variants.count(gaps.size, "branch", "branches")} of view code ran in no picture, " \
                 "so no picture here shows #{gaps.size == 1 ? "it" : "them"}:"
        lines << ""
        gaps.each { |gap| lines << "- `#{gap}` `#{gap.code.delete("`")}`: #{gap.why}" }
      end
      lines
    end

    def section(screen, pictures)
      lines = ["### `#{screen.name}`", ""]
      lines << "#{screen.difference.to_s.capitalize}." << "" if screen.difference
      before = pictures[[screen.name, :base]]
      after = pictures[[screen.name, :head]]
      case screen.answer
      when "changed"
        lines << "| Before | After |" << "| --- | --- |"
        lines << "| #{shown(before, "#{screen.name}, before", screen.base)} " \
                 "| #{shown(after, "#{screen.name}, after", screen.head)} |"
      when "removed" then lines << shown(before, "#{screen.name}, as it was", screen.base)
      else lines << shown(after, screen.name, screen.head)
      end
      lines << ""
    end

    def shown(picture, alt, path)
      picture ? "![#{alt}](#{picture})" : "No room for the picture here: `#{path}` in the `renders` workflow artifact."
    end

    # report/: report.md and a copy of each picture it shows, under names that differ, since that is all an
    # attachment keeps. Pictures go to the screens a reader needs first.
    def write_report
      folder = File.join(@directory, "report")
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      pictures = {}
      Screens::ANSWERS.flat_map { |answer| answered(answer) }.each do |screen|
        wanted = { base: screen.answer == "no change" ? nil : screen.base, head: screen.head }.compact
        next if pictures.size + wanted.size > PICTURES

        wanted.each do |side, path|
          pictures[[screen.name, side]] = side == :base ? "#{screen.name}.before.png" : "#{screen.name}.png"
          FileUtils.cp(File.join(@directory, path), File.join(folder, pictures[[screen.name, side]]))
        end
      end
      File.write(File.join(folder, "report.md"), markdown(pictures))
    end
  end
end

if $PROGRAM_NAME == __FILE__
  against = ARGV.index("--against") && ARGV.delete_at(ARGV.index("--against") + 1)
  ARGV.delete("--against")
  directory = ARGV.fetch(0) { abort "usage: ruby renders/report.rb DIRECTORY [--against REF]" }
  report = Renders::Report.new(directory, root: File.expand_path("..", __dir__), against: against)
  report.write
  puts report.summary
  unless report.complete?
    warn report.complaints(annotations: ENV.key?("GITHUB_ACTIONS"))
    exit 1
  end
end
