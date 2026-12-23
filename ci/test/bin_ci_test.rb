# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"

class BinCITest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def run_on(system, *arguments, red: nil)
    Dir.mktmpdir do |checkout|
      FileUtils.mkdir_p(["#{checkout}/bin", "#{checkout}/stubs"])
      FileUtils.cp(File.join(ROOT, "bin/ci"), "#{checkout}/bin/ci")
      %w[bin/setup bin/check-comments stubs/xcrun stubs/xcodebuild stubs/swift stubs/swift-format stubs/ruby].each do |tool|
        name = File.basename(tool)
        stub(checkout, tool, "echo #{name} \"$@\" >> \"#{checkout}/ran\"\n#{"exit 1" if name == red}")
      end
      stub(checkout, "stubs/uname", "echo #{system}")
      out, status = Open3.capture2e({ "PATH" => "#{checkout}/stubs:#{ENV.fetch("PATH")}", "GITHUB_ACTIONS" => nil },
                                    "#{checkout}/bin/ci", *arguments)
      ran = File.exist?("#{checkout}/ran") ? File.readlines("#{checkout}/ran").map { |line| line.split.first }.uniq : []
      return [status.success?, out.dup.force_encoding("UTF-8"), ran]
    end
  end

  def stub(checkout, path, script)
    File.write("#{checkout}/#{path}", "#!/bin/sh\n#{script}\n")
    File.chmod(0o755, "#{checkout}/#{path}")
  end

  def test_on_linux_it_runs_what_linux_can_and_names_what_is_left_to_ci
    green, out, ran = run_on("Linux")
    assert green, out
    assert_equal %w[check-comments ruby swift swift-format], ran.sort
    assert_match(/not checked here.*xcodegen build, the UI tests and the renders/, out)
    refute_match(/✅ (xcodegen|app build)/, out)
  end

  def test_on_linux_a_step_that_fails_is_still_red
    green, out, = run_on("Linux", red: "swift")
    refute green
    assert_includes out, "❌ core tests"
  end

  def test_on_linux_a_step_asked_for_by_name_that_needs_a_mac_is_red_not_skipped
    [%w[xcodegen], %w[lint build], %w[ui-test], %w[--ui]].each do |arguments|
      green, out, ran = run_on("Linux", *arguments)
      refute green, arguments.join(" ")
      assert_match(/❌ \S+ needs a Mac/, out)
      refute_includes ran, "xcodebuild"
    end
  end

  def test_on_a_mac_it_runs_everything
    green, out, ran = run_on("Darwin")
    assert green, out
    assert_equal %w[check-comments ruby setup swift xcodebuild xcrun], ran.sort
    refute_includes out, "not checked here"
  end
end
