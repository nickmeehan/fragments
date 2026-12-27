# frozen_string_literal: true

require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"

class HooksTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def hook(name, input, checkout = ROOT)
    out, status = Open3.capture2e({ "CLAUDE_PROJECT_DIR" => checkout }, File.join(ROOT, ".claude/hooks/#{name}"),
                                  stdin_data: JSON.generate(input))
    [status.exitstatus, out]
  end

  def edit(text)
    hook("guard-edits.sh", { "tool_input" => { "file_path" => "FragmentsCore/Tests/ATest.swift", "new_string" => text } })
  end

  def test_an_edit_that_skips_a_test_or_a_lint_is_blocked_however_long_it_is
    a_pipe_and_more = "\nlet padding = 1" * 30_000
    ["throw XCTSkip()", "@Test(.disabled())", ".disabled(\"flaky\")"].each do |skipping|
      assert_equal 2, edit(skipping).first, skipping
      assert_equal 2, edit(skipping + a_pipe_and_more).first, "#{skipping}, at the start of a long edit"
      assert_equal 2, edit(a_pipe_and_more + skipping).first, "#{skipping}, at the end of a long edit"
    end
    assert_equal 0, edit("@Test func aDisabledRowIsDim() {}#{a_pipe_and_more}").first
  end

  def in_a_checkout
    Dir.mktmpdir do |checkout|
      %w[bin ci Fragments .claude].each { |folder| FileUtils.mkdir_p("#{checkout}/#{folder}") }
      File.write("#{checkout}/bin/ci", "#!/bin/sh\necho run >> tmp/runs\n[ ! -e tmp/red ] || { echo '❌ lint'; exit 1; }\n")
      File.chmod(0o755, "#{checkout}/bin/ci")
      %w[ci/a_test.rb Fragments/A.swift .claude/settings.json].each { |file| File.write("#{checkout}/#{file}", "") }
      File.write("#{checkout}/.gitignore", "/tmp/\n")
      [%w[init -q], %w[add -A],
       %w[-c user.name=test -c user.email=test@example.com commit -q -m start]].each do |arguments|
        assert system({ "GIT_CONFIG_GLOBAL" => "/dev/null" }, "git", "-C", checkout, *arguments)
      end
      long_ago(Dir.glob("#{checkout}/{*,.*,.claude/*,*/*}").select { |path| File.file?(path) }, 7200)
      yield checkout
    end
  end

  def stop(checkout, already_told: false)
    hook("check-ci.sh", { "stop_hook_active" => already_told }, checkout)
  end

  def runs(checkout)
    File.exist?("#{checkout}/tmp/runs") ? File.readlines("#{checkout}/tmp/runs").size : 0
  end

  def long_ago(paths, seconds)
    paths.each { |path| File.utime(Time.now - seconds, Time.now - seconds, path) }
  end

  def test_a_session_stops_only_once_whatever_it_changed_is_green
    in_a_checkout do |checkout|
      assert_equal 0, stop(checkout).first
      assert_equal 0, runs(checkout), "nothing changed, nothing to check"
      { "a source changed" => -> { File.write("#{checkout}/Fragments/A.swift", "a") },
        "a check changed" => -> { File.write("#{checkout}/ci/a_test.rb", "a") },
        "a file deleted" => -> { FileUtils.rm("#{checkout}/Fragments/A.swift") },
        "a new file" => -> { File.write("#{checkout}/new.yml", "a") },
        "a hook changed" => -> { File.write("#{checkout}/.claude/settings.json", "a") } }.each do |what, change|
        before = runs(checkout)
        change.call
        assert_equal 0, stop(checkout).first, what
        assert_equal before + 1, runs(checkout), "#{what}: bin/ci runs"
        assert_equal 0, stop(checkout).first
        assert_equal before + 1, runs(checkout), "#{what}: and once it's green, not again"
        long_ago(Dir.glob("#{checkout}/{*,.*,.claude/*,*/*}").select { |path| File.file?(path) }, 7200)
        long_ago(["#{checkout}/tmp/.ci_green"], 3600)
      end
    end
  end

  def test_a_red_gate_keeps_the_session_going_and_says_which_step
    in_a_checkout do |checkout|
      FileUtils.rm("#{checkout}/Fragments/A.swift")
      FileUtils.mkdir_p("#{checkout}/tmp")
      FileUtils.touch("#{checkout}/tmp/red")
      status, out = stop(checkout)
      assert_equal 2, status
      assert_includes out.dup.force_encoding("UTF-8"), "❌ lint"
      assert_equal 0, stop(checkout, already_told: true).first, "a session told once may stop, or it never could"
    end
  end
end
