# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"

class PrePushTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  WHO = { "GIT_AUTHOR_NAME" => "test", "GIT_AUTHOR_EMAIL" => "test@example.com", "GIT_COMMITTER_NAME" => "test",
          "GIT_COMMITTER_EMAIL" => "test@example.com", "GIT_CONFIG_GLOBAL" => "/dev/null" }.freeze

  def setup
    @checkout = Dir.mktmpdir
    FileUtils.mkdir_p(["#{@checkout}/bin", "#{@checkout}/.githooks"])
    FileUtils.cp(File.join(ROOT, ".githooks/pre-push"), "#{@checkout}/.githooks/")
    File.write("#{@checkout}/bin/ci", <<~SH)
      #!/bin/sh
      ! env | grep -q ^GIT_DIR= || exit 1
      [ ! -e formats ] || echo x >> state
      grep -qx green state
    SH
    File.chmod(0o755, "#{@checkout}/bin/ci")
    File.write("#{@checkout}/.gitignore", "/formats\n/remote.git/\n/linked/\n")
    assert_git("init", "-q", "--bare", "remote.git")
    assert_git("init", "-q", "-b", "work")
    assert_git("config", "core.hooksPath", ".githooks")
  end

  def teardown
    FileUtils.rm_rf(@checkout)
  end

  def git(*arguments)
    out, status = Open3.capture2e(WHO, "git", *arguments, chdir: @checkout)
    [status.success?, out]
  end

  def assert_git(*arguments)
    done, out = git(*arguments)
    assert done, out
  end

  def commit(state)
    File.write("#{@checkout}/state", "#{state}\n")
    assert_git("add", "-A")
    assert_git("commit", "-q", "-m", state)
  end

  def refute_pushed(what, why)
    pushed, out = git("push", "remote.git", what)
    refute pushed
    assert_includes out, "Not pushed: #{why}"
  end

  def test_only_a_commit_that_passes_is_pushed
    commit("red")
    refute_pushed("work", "bin/ci is red")
    commit("green")
    assert_git("push", "remote.git", "work")
  end

  def test_main_only_takes_pull_requests
    commit("green")
    refute_pushed("work:main", "main only takes pull requests")
    refute_pushed("HEAD@{0 seconds ago}:refs/heads/main", "main only takes pull requests")
    assert_git("push", "remote.git", "work")
    assert_git("--git-dir", "remote.git", "update-ref", "refs/heads/main", "refs/heads/work")
    refute_pushed(":main", "main only takes pull requests")
  end

  def test_a_commit_is_checked_however_its_name_is_spelled
    commit("red")
    refute_pushed("HEAD@{0 seconds ago}:refs/heads/spelled", "bin/ci is red")
  end

  def test_from_a_worktree_the_checks_are_not_pointed_at_the_repo
    commit("green")
    assert_git("worktree", "add", "-q", "linked", "-b", "linked")
    assert_git("-C", "linked", "push", "#{@checkout}/remote.git", "linked")
  end

  def test_what_is_pushed_is_what_is_checked
    commit("red")
    commit("green")
    refute_pushed("HEAD~1:refs/heads/older", "check out what you push")
    File.write("#{@checkout}/formats", "")
    refute_pushed("work", "bin/ci changed files")
    refute_pushed("work", "commit or stash")
  end

  def test_deleting_a_branch_checks_nothing
    commit("green")
    assert_git("push", "remote.git", "work")
    commit("red")
    assert_git("push", "remote.git", ":work")
  end
end
