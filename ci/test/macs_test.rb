# frozen_string_literal: true

require "minitest/autorun"
require_relative "../macs"

class MacsTest < Minitest::Test
  def job(name, conclusion, runner: 7)
    { "name" => name, "conclusion" => conclusion, "runner_id" => runner }
  end

  def dropped(name)
    job(name, "cancelled", runner: 0)
  end

  def ci_run(conclusion, attempt: 1, status: "completed")
    { "id" => 1, "status" => status, "conclusion" => conclusion, "run_attempt" => attempt }
  end

  def test_a_job_github_dropped_is_asked_for_again
    assert_equal :ask_again, Macs.verdict(ci_run("failure"), [job("lint", "success"), dropped("ui tests 2/4"), job("ui", "failure")])
    assert_equal :ask_again, Macs.verdict(ci_run("failure"), [dropped("build"), dropped("renders"), job("ui", "failure"),
                                                          job("report", "failure"), job("ui tests", "skipped", runner: nil)])
    assert_equal :ask_again, Macs.verdict(ci_run("failure", attempt: 2), [dropped("renders")])
  end

  def test_a_job_that_ran_and_failed_ends_it
    assert_equal :over, Macs.verdict(ci_run("failure"), [job("core", "failure"), dropped("renders")])
    assert_equal :over, Macs.verdict(ci_run("failure"), [job("renders", "timed_out"), dropped("build")])
    assert_equal :over, Macs.verdict(ci_run("failure"), [job("renders", "cancelled"), dropped("build")])
    assert_equal :over, Macs.verdict(ci_run("failure"), [job("ui tests 1/4", "success"), job("ui", "failure")])
  end

  def test_a_run_somebody_cancelled_stays_cancelled
    assert_equal :over, Macs.verdict(ci_run("cancelled"), [dropped("build"), job("core", "cancelled")])
  end

  def test_a_green_run_ends_it
    assert_equal :over, Macs.verdict(ci_run("success"), [job("build", "success")])
  end

  def test_the_last_attempt_ends_with_no_mac
    assert_equal :no_mac, Macs.verdict(ci_run("failure", attempt: Macs::ATTEMPTS), [dropped("build")])
  end

  class FakeGitHub
    attr_reader :reruns

    def initialize(*runs, jobs: [], newest: 1)
      @runs, @jobs, @newest = runs, jobs, newest
      @reruns = 0
    end

    def get(path)
      case path
      when /head_sha=/ then { "workflow_runs" => @runs.empty? ? [] : [{ "id" => 1 }] }
      when /workflows/ then { "workflow_runs" => [{ "id" => @newest }] }
      when /jobs/ then { "jobs" => @jobs }
      else @runs.size > 1 ? @runs.shift : @runs.first
      end
    end

    def post(_path)
      @reruns += 1
    end
  end

  def follow(github, event: "pull_request")
    Macs.follow(github, sha: "abc", branch: "x", event: event, pause: -> {})
  end

  def test_it_asks_once_for_each_attempt_however_slowly_github_starts_the_next
    github = FakeGitHub.new(ci_run(nil, status: "queued"), ci_run("failure"), ci_run("failure"), ci_run(nil, attempt: 2, status: "queued"),
                            ci_run("success", attempt: 2), jobs: [dropped("build")])
    capture_io { assert_includes follow(github), "ended success on attempt 2" }
    assert_equal 1, github.reruns
  end

  def test_it_gives_up_red_once_every_attempt_got_no_mac
    github = FakeGitHub.new(ci_run("failure"), ci_run("failure", attempt: 2), ci_run("failure", attempt: 3), jobs: [dropped("build")])
    _, said = capture_io { assert_raises(SystemExit) { follow(github) } }
    assert_includes said, "GitHub had no Mac for build, 3 times over"
    assert_equal 2, github.reruns
  end

  def test_it_never_brings_back_a_run_a_newer_commit_replaced
    github = FakeGitHub.new(ci_run("failure"), jobs: [dropped("build")], newest: 2)
    assert_includes follow(github), "newer commit"
    assert_equal 0, github.reruns
  end

  def test_a_commit_with_no_ci_run_ends_it
    assert_includes follow(FakeGitHub.new), "no ci run"
  end
end
