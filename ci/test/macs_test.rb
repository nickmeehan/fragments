# frozen_string_literal: true

require "minitest/autorun"
require_relative "../macs"

class MacsTest < Minitest::Test
  NOW = Time.now

  def job(name, conclusion, runner: 7)
    { "name" => name, "conclusion" => conclusion, "runner_id" => runner }
  end

  def dropped(name)
    job(name, "cancelled", runner: 0)
  end

  def waiting(name, seconds, label: Macs::LADDER.first)
    job(name, nil, runner: 0).merge("status" => "queued", "labels" => [label], "created_at" => (NOW - seconds).iso8601)
  end

  def running(name)
    job(name, nil).merge("status" => "in_progress")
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
    assert_equal :no_mac, Macs.verdict(ci_run("failure", attempt: Macs::LADDER.size), [dropped("build")])
  end

  def better_asked_elsewhere?(*jobs, attempt: 1)
    Macs.better_asked_elsewhere(ci_run(nil, attempt: attempt, status: "queued"), jobs, NOW).any?
  end

  def test_after_three_minutes_a_job_is_better_asked_for_elsewhere
    assert better_asked_elsewhere?(waiting("build", 200), job("lint", "success"), running("report"))
    refute better_asked_elsewhere?(waiting("build", 100))
    refute better_asked_elsewhere?(waiting("lint", 200, label: "macos-26-intel"))
  end

  def test_nothing_that_is_running_is_stopped_and_nothing_broken_is_asked_for
    refute better_asked_elsewhere?(waiting("ui tests 2/4", 200), running("ui tests 1/4"))
    refute better_asked_elsewhere?(waiting("renders", 200), job("core", "failure"))
  end

  def test_it_waits_its_turn_when_the_next_attempt_asks_the_same_macs
    last = Macs::LADDER.size
    assert_equal Macs::LADDER[last - 1], Macs::LADDER[last - 2]
    refute better_asked_elsewhere?(waiting("build", 800), attempt: last - 1)
    refute better_asked_elsewhere?(waiting("build", 800), attempt: last)
    refute better_asked_elsewhere?(waiting("build", 800), attempt: last + 1)
  end

  def test_a_run_it_stopped_itself_is_asked_for_again
    assert_equal :ask_again, Macs.verdict(ci_run("cancelled"), [dropped("build"), job("report", "cancelled")], moving_on: true)
  end

  class FakeGitHub
    attr_reader :reruns, :cancels

    def initialize(*runs, jobs: [], newest: 1)
      @runs, @jobs, @newest = runs, jobs, newest
      @reruns = @cancels = 0
    end

    def get(path)
      case path
      when /head_sha=/ then { "workflow_runs" => @runs.empty? ? [] : [{ "id" => 1 }] }
      when /workflows/ then { "workflow_runs" => [{ "id" => @newest }] }
      when /jobs/ then { "jobs" => @jobs.first.is_a?(Array) && @jobs.size > 1 ? @jobs.shift : @jobs.flatten }
      else @runs.size > 1 ? @runs.shift : @runs.first
      end
    end

    def post(path)
      path.end_with?("/cancel") ? @cancels += 1 : @reruns += 1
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

  def test_it_stops_a_run_nobody_takes_once_and_asks_for_it_elsewhere
    github = FakeGitHub.new(ci_run(nil, status: "queued"), ci_run(nil, status: "queued"), ci_run("cancelled"),
                            ci_run("success", attempt: 2),
                            jobs: [[waiting("build", 200)], [waiting("build", 220)], [dropped("build")]])
    said, = capture_io { assert_includes follow(github), "ended success on attempt 2" }
    assert_equal [1, 1], [github.cancels, github.reruns]
    assert_includes said, "Asking #{Macs::LADDER[1]}"
  end

  def test_it_gives_up_red_once_every_attempt_got_no_mac
    attempts = (1..Macs::LADDER.size).map { |attempt| ci_run("failure", attempt: attempt) }
    github = FakeGitHub.new(*attempts, jobs: [dropped("build")])
    _, said = capture_io { assert_raises(SystemExit) { follow(github) } }
    assert_includes said, "No Mac anywhere for build, #{Macs::LADDER.size} times over"
    assert_equal Macs::LADDER.size - 1, github.reruns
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
