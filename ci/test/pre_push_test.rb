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
    @folder = Dir.mktmpdir
    @checkout = File.join(@folder, "checkout")
    @remote = File.join(@folder, "remote.git")
    FileUtils.mkdir_p(["#{@checkout}/bin", "#{@checkout}/.githooks"])
    FileUtils.cp(File.join(ROOT, ".githooks/pre-push"), "#{@checkout}/.githooks/")
    script(@checkout, "bin/ci", "cat state >> '#{@folder}/checked'\ngrep -qx green state")
    git("init", "-q", "--bare", @remote)
    git("init", "-q", "-b", "main")
    git("config", "core.hooksPath", ".githooks")
    git("remote", "add", "origin", @remote)
  end

  def teardown
    FileUtils.rm_rf(@folder)
  end

  def script(folder, path, lines)
    File.write("#{folder}/#{path}", "#!/bin/sh\n#{lines}\n")
    File.chmod(0o755, "#{folder}/#{path}")
  end

  def try(*arguments, folder: @checkout)
    out, status = Open3.capture2e(WHO, "git", *arguments, chdir: folder)
    [status.success?, out]
  end

  def git(*arguments, **options)
    done, out = try(*arguments, **options)
    assert done, out
    out
  end

  def commit(state, folder: @checkout)
    File.write("#{folder}/state", "#{state}\n")
    git("add", "-A", folder: folder)
    git("commit", "-q", "--allow-empty", "-m", state, folder: folder)
  end

  def checked
    File.exist?("#{@folder}/checked") ? File.readlines("#{@folder}/checked", chomp: true) : []
  end

  def on_the_remote
    git("for-each-ref", "--format=%(refname:short)", folder: @remote).split
  end

  def test_a_commit_that_passes_is_pushed_and_one_that_fails_is_not
    commit("green")
    git("push", "origin", "HEAD:refs/heads/good")
    commit("red")
    pushed, out = try("push", "origin", "HEAD:refs/heads/bad")
    refute pushed
    assert_includes out, "Not pushed: bin/ci is red"
    assert_equal ["good"], on_the_remote
  end

  def test_the_commit_is_checked_and_not_the_files_beside_it
    commit("red")
    File.write("#{@checkout}/state", "green\n")
    refute try("push", "origin", "HEAD:refs/heads/bad").first
    git("commit", "-qam", "mend")
    File.write("#{@checkout}/state", "red\n")
    git("push", "origin", "HEAD:refs/heads/good")
    assert_equal "red\n", File.read("#{@checkout}/state")
  end

  def test_a_commit_that_passed_is_not_checked_again_and_one_that_failed_is
    commit("green")
    git("push", "origin", "HEAD:refs/heads/one")
    git("push", "origin", "HEAD:refs/heads/two")
    assert_equal %w[green], checked
    commit("red")
    2.times { refute try("push", "origin", "HEAD:refs/heads/three").first }
    assert_equal %w[green red red], checked
  end

  def test_every_branch_in_a_push_is_checked
    commit("green")
    git("branch", "base")
    commit("red")
    refute try("push", "origin", "base", "main").first
    assert_empty on_the_remote
  end

  def test_deleting_a_branch_checks_nothing
    commit("green")
    git("push", "origin", "HEAD:refs/heads/old")
    git("push", "origin", "--delete", "old")
    assert_equal %w[green], checked
  end

  def test_a_push_from_another_worktree_is_checked_too
    commit("green")
    side = File.join(@folder, "side")
    git("worktree", "add", "-q", "-b", "side", side)
    commit("red", folder: side)
    refute try("push", "origin", "side", folder: side).first
    commit("green", folder: side)
    git("push", "origin", "side", folder: side)
    assert_equal ["side"], on_the_remote
  end

  def test_setup_turns_the_check_on_and_leaves_ci_s_checkouts_alone
    FileUtils.mkdir_p("#{@checkout}/ci")
    FileUtils.cp(File.join(ROOT, "bin/setup"), "#{@checkout}/bin/")
    script(@checkout, "ci/linux-swift.sh", "exit 0")
    script(@checkout, "uname", "echo Linux")
    git("config", "--unset", "core.hooksPath")
    path = "#{@checkout}:#{ENV.fetch("PATH")}"
    [["true", ""], [nil, ".githooks\n"]].each do |ci, hooks|
      assert system({ "CI" => ci, "PATH" => path }, "#{@checkout}/bin/setup")
      assert_equal hooks, try("config", "core.hooksPath").last
    end
  end
end
