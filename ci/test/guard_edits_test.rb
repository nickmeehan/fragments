# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "open3"

class GuardEditsTest < Minitest::Test
  GUARD = File.expand_path("../../.claude/hooks/guard-edits.sh", __dir__)

  def edit(text)
    input = { "tool_input" => { "file_path" => "FragmentsCore/Tests/ATest.swift", "new_string" => text } }
    Open3.capture2e(GUARD, stdin_data: JSON.generate(input)).last.exitstatus
  end

  def test_an_edit_that_skips_a_test_or_a_lint_is_blocked_however_long_it_is
    a_pipe_and_more = "\nlet padding = 1" * 30_000
    ["throw XCTSkip()", "@Test(.disabled())", ".disabled(\"flaky\")"].each do |skipping|
      assert_equal 2, edit(skipping), skipping
      assert_equal 2, edit(skipping + a_pipe_and_more), "#{skipping}, at the start of a long edit"
      assert_equal 2, edit(a_pipe_and_more + skipping), "#{skipping}, at the end of a long edit"
    end
    assert_equal 0, edit("@Test func aDisabledRowIsDim() {}#{a_pipe_and_more}")
  end
end
