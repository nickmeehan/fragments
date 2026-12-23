# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"

class GuardBashTest < Minitest::Test
  GUARD = File.expand_path("../../.claude/hooks/guard-bash.sh", __dir__)

  def blocked?(command)
    Dir.mktmpdir do |folder|
      input = JSON.generate("tool_name" => "Bash", "tool_input" => { "command" => command })
      _, status = Open3.capture2e({ "CLAUDE_PROJECT_DIR" => folder }, GUARD, stdin_data: input)
      return status.exitstatus == 2
    end
  end

  def test_a_push_cannot_skip_its_check
    ["git push --no-verify origin claude/x", "git -C fragments push origin x --no-verify",
     "git -c core.hooksPath=/dev/null push origin x", "git config core.hooksPath /tmp/none",
     "git config core.hooksPath '' && git push", "git config --unset core.hooksPath"].each do |command|
      assert blocked?(command), command
    end
  end

  def test_what_only_mentions_skipping_it_goes_through
    ["git push -u origin claude/x", "git commit -m 'docs: why git push --no-verify is blocked'",
     "git config core.hooksPath .githooks", "git config --get core.hooksPath 2>/dev/null"].each do |command|
      refute blocked?(command), command
    end
  end

  def test_what_it_blocked_before_it_still_blocks
    ["git push --force origin x", "git push origin main", "tccutil reset All"].each do |command|
      assert blocked?(command), command
    end
  end
end
