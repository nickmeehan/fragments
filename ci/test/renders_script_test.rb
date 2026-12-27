# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"

class RendersScriptTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def opened_by_the_tour
    Dir.mktmpdir do |checkout|
      FileUtils.mkdir_p(%w[bin stubs fixtures build/DerivedData/Build/Products/Debug/Fragments.app].map { |dir| "#{checkout}/#{dir}" })
      FileUtils.cp(File.join(ROOT, "bin/renders"), "#{checkout}/bin/")
      { "open" => %(printf '%s\\n' "$@" > "#{checkout}/opened"), "caffeinate" => "exit 0" }.each do |tool, script|
        File.write("#{checkout}/stubs/#{tool}", "#!/bin/sh\n#{script}\n")
        File.chmod(0o755, "#{checkout}/stubs/#{tool}")
      end
      out, status = Open3.capture2e({ "PATH" => "#{checkout}/stubs:#{ENV["PATH"]}", "CLAUDE_CODE_CHILD_SESSION" => nil },
                                    "#{checkout}/bin/renders", "tour")
      assert status.success?, out
      return File.readlines("#{checkout}/opened", chomp: true)
    end
  end

  def test_every_run_draws_the_same_pixels
    settings = opened_by_the_tour.each_cons(2).to_a
    assert_includes settings, ["-AppleShowScrollBars", "WhenScrolling"], "a Mac with a mouse draws scroll bars that stay"
    assert_includes settings, ["-NSTextInsertionPointBlinkPeriodOff", "1"], "a caret that blinks is in one picture and not the next"
    on = settings.to_h.fetch("-NSTextInsertionPointBlinkPeriodOn") { flunk "a caret that blinks is in one picture and not the next" }
    assert_operator on.to_i, :>, 300_000, "the caret stays on for longer than the tour takes, in milliseconds"
  end

  def test_the_tour_stays_away_from_the_user_s_data
    given = opened_by_the_tour.each_cons(2).filter_map { |flag, value| value[/\A\w+/] if flag == "--env" }
    %w[FRAGMENTS_DIR FRAGMENTS_NO_DICTATION FRAGMENTS_CHOICES_IN_MEMORY FRAGMENTS_REX FRAGMENTS_RELEASES].each do |variable|
      assert_includes given, variable, "without it the tour reaches the user's fragments, preferences, dictation, Rex or GitHub"
    end
  end
end
