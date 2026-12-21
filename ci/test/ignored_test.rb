# frozen_string_literal: true

require "minitest/autorun"
require "open3"

class IgnoredTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def ignored?(path)
    _, status = Open3.capture2e("git", "check-ignore", "-q", "--no-index", path, chdir: ROOT)
    status.success?
  end

  def assert_ignored(paths)
    assert_empty paths.reject { |path| ignored?(path) }, "these must stay out of git"
  end

  def test_what_xcodegen_generates_is_never_committed
    assert_ignored %w[Fragments.xcodeproj/project.pbxproj Fragments/Info.plist Fragments/Fragments.entitlements]
  end

  def test_build_output_is_never_committed
    assert_ignored %w[build/x DerivedData/x FragmentsCore/.build/x FragmentsCore/.swiftpm/x
                      Fragments.xcodeproj/xcuserdata/x]
  end

  def test_agent_state_is_never_committed
    assert_ignored %w[log/agent_audit.jsonl tmp/ci_step.log .claude/worktrees/x/README.md .DS_Store site/.DS_Store]
  end

  def test_a_docs_folder_an_older_checkout_still_holds_is_never_committed
    assert_ignored %w[docs/roadmap.md]
  end

  def test_the_sources_are_not_ignored
    sources = %w[project.yml bin/ci Fragments/FragmentsApp.swift FragmentsCore/Package.swift site/index.html
                 fixtures/releases.json .github/workflows/ci.yml .claude/settings.json]
    assert_empty sources.select { |path| ignored?(path) }, "these are the project"
  end
end
