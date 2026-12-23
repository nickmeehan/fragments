#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "net/http"
require "time"

module Macs
  WORKFLOW = File.read(File.expand_path("../.github/workflows/ci.yml", __dir__), encoding: "UTF-8")
  LADDER = JSON.parse(WORKFLOW[/fromJSON\('(\{"1":[^']+\})'\)/, 1]).values.freeze
  LONG_ENOUGH = 180
  ANSWER_FOR_OTHER_JOBS = %w[ui report].freeze

  module_function

  def dropped(jobs)
    jobs.select { |job| job["conclusion"] == "cancelled" && job["runner_id"].to_i.zero? }
  end

  def broken(jobs)
    ended_badly = jobs.select { |job| %w[failure timed_out cancelled].include?(job["conclusion"]) }
    (ended_badly - dropped(jobs)).reject { |job| ANSWER_FOR_OTHER_JOBS.include?(job["name"]) }
  end

  def better_asked_elsewhere(run, jobs, now)
    here, beyond = LADDER[run["run_attempt"] - 1, 2]
    return [] if beyond.nil? || beyond == here || broken(jobs).any?
    return [] if jobs.any? { |job| job["status"] == "in_progress" && !ANSWER_FOR_OTHER_JOBS.include?(job["name"]) }

    jobs.select do |job|
      job["status"] == "queued" && job["labels"].include?(here) && now - Time.parse(job["created_at"]) > LONG_ENOUGH
    end
  end

  def verdict(run, jobs, moving_on: false)
    ended_without_a_mac = run["conclusion"] == "failure" || (moving_on && run["conclusion"] == "cancelled")
    return :over unless ended_without_a_mac && dropped(jobs).any? && broken(jobs).empty?

    run["run_attempt"] < LADDER.size ? :ask_again : :no_mac
  end

  def follow(github, sha:, branch:, event:, pause: -> { sleep 20 }, patience: 15)
    found = "actions/workflows/ci.yml/runs?head_sha=#{sha}&branch=#{branch}&event=#{event}&per_page=1"
    until (run = github.get(found)["workflow_runs"].first)
      return "This commit has no ci run." if (patience -= 1).negative?

      pause.call
    end
    id = run["id"]
    attempt = 1
    moving_on = false
    loop do
      run = github.get("actions/runs/#{id}")
      jobs = github.get("actions/runs/#{id}/jobs?per_page=100")["jobs"]
      if run["status"] != "completed" || run["run_attempt"] < attempt
        if !moving_on && run["run_attempt"] >= attempt && better_asked_elsewhere(run, jobs, Time.now).any?
          puts "No Mac at #{LADDER[run["run_attempt"] - 1]} in #{LONG_ENOUGH / 60} minutes. Stopping this attempt to ask elsewhere."
          github.post("actions/runs/#{id}/cancel")
          moving_on = true
        end
        pause.call
        next
      end
      names = dropped(jobs).map { |job| job["name"] }.join(", ")
      case verdict(run, jobs, moving_on: moving_on)
      when :over then return "ci ended #{run["conclusion"]} on attempt #{run["run_attempt"]}. No job is still short of a Mac."
      when :no_mac then abort "::error::No Mac anywhere for #{names}, #{LADDER.size} times over. Re-run ci's failed jobs later."
      end
      return "A newer commit's ci run has taken over." if superseded?(github, id, branch, event)

      puts "No Mac for #{names}. Asking #{LADDER[run["run_attempt"]]}."
      github.post("actions/runs/#{id}/rerun-failed-jobs")
      attempt = run["run_attempt"] + 1
      moving_on = false
    end
  end

  def superseded?(github, id, branch, event)
    event == "pull_request" &&
      github.get("actions/workflows/ci.yml/runs?branch=#{branch}&event=#{event}&per_page=1")["workflow_runs"].first["id"] != id
  end
end

class GitHub
  def initialize(repository, token, api: "https://api.github.com")
    @base = "#{api}/repos/#{repository}/"
    @headers = { "Authorization" => "Bearer #{token}", "Accept" => "application/vnd.github+json" }
    @seen = {}
  end

  def get(path)
    etag, body = @seen[path]
    response = patiently { Net::HTTP.get_response(URI(@base + path), etag ? @headers.merge("If-None-Match" => etag) : @headers) }
    return body if response.is_a?(Net::HTTPNotModified)

    (@seen[path] = [response["etag"], JSON.parse(response.body)]).last
  end

  def post(path)
    patiently { Net::HTTP.post(URI(@base + path), "", @headers) }
  end

  private

  def patiently
    tries = 0
    begin
      response = yield
      return response if response.is_a?(Net::HTTPSuccess) || response.is_a?(Net::HTTPNotModified)

      raise "GitHub answered #{response.code}: #{response.body}"
    rescue StandardError => e
      raise if (tries += 1) > 5

      warn "#{e.message[0, 200]}. Trying again."
      sleep 10 * tries
      retry
    end
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  sha, branch, event = ENV.values_at("SHA", "BRANCH", "GITHUB_EVENT_NAME")
  puts Macs.follow(GitHub.new(ENV.fetch("GITHUB_REPOSITORY"), ENV.fetch("GH_TOKEN")),
                   sha: sha, branch: URI.encode_www_form_component(branch), event: event)
end
