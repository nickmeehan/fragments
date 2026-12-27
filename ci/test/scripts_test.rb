# frozen_string_literal: true

require "minitest/autorun"

class ScriptsTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def bash_scripts
    `git -C "#{ROOT}" ls-files -z -co --exclude-standard`.split("\0").map { |path| [path, File.join(ROOT, path)] }
      .select { |_, file| File.file?(file) && File.binread(file, 60).to_s.match?(/\A#!.*\bbash\b/) }
      .to_h { |path, file| [path, File.read(file, encoding: "UTF-8")] }
  end

  def test_a_script_fails_when_any_part_of_a_pipe_does
    refute_empty bash_scripts
    assert_empty bash_scripts.reject { |_, source| source.match?(/\Aset -e?uo pipefail$/) || source.lines[1].to_s.match?(/\Aset -e?uo pipefail$/) }.keys,
                 "the second line is set -uo pipefail"
  end

  def test_no_pipe_ends_in_a_grep_that_stops_reading_early
    early = bash_scripts.flat_map do |path, source|
      source.lines.grep(/\|\s*grep\s+(?:-\w+\s+)*-\w*q/).map { |line| "#{path}: #{line.strip}" }
    end
    assert_empty early, "grep -q leaves at the first match, what feeds a long text to it dies of that, and pipefail " \
                        "calls the match a failure: grep -q … <<< \"$text\""
  end
end
