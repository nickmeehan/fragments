#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "net/http"

module Macs
  ATTEMPTS = 3
  ANSWER_FOR_OTHER_JOBS = %w[ui report].freeze

  module_function

  def dropped(jobs)
    jobs.select { |job| job["conclusion"] == "cancelled" && job["runner_id"].to_i.zero? }
  end

  def broken(jobs)
    ended_badly = jobs.select { |job| %w[failure timed_out cancelled].include?(job["conclusion"]) }
    (ended_badly - dropped(jobs)).reject { |job| ANSWER_FOR_OTHER_JOBS.include?(job["name"]) }
  end

  def verdict(run, jobs)
    return :over unless run["conclusion"] == "failure" && dropped(jobs).any? && broken(jobs).empty?

    run["run_attempt"] < ATTEMPTS ? :ask_again : :no_mac
  end

  def follow(github, sha:, branch:, event:, pause: -> { sleep 20 }, patience: 15)
    found = "actions/workflows/ci.yml/runs?head_sha=#{sha}&branch=#{branch}&event=#{event}&per_page=1"
    until (run = github.get(found)["workflow_runs"].first)
      return "This commit has no ci run." if (patience -= 1).negative?

      pause.call
    end
    id = run["id"]
    attempt = 1
    loop do
      run = github.get("actions/runs/#{id}")
      if run["status"] != "completed" || run["run_attempt"] < attempt
        pause.call
        next
      end
      jobs = github.get("actions/runs/#{id}/jobs?per_page=100")["jobs"]
      names = dropped(jobs).map { |job| job["name"] }.join(", ")
      case verdict(run, jobs)
      when :over then return "ci ended #{run["conclusion"]} on attempt #{run["run_attempt"]}. No job is still short of a Mac."
      when :no_mac then abort "::error::GitHub had no Mac for #{names}, #{ATTEMPTS} times over. Re-run ci's failed jobs later."
      end
      return "A newer commit's ci run has taken over." if superseded?(github, id, branch, event)

      puts "GitHub had no Mac for #{names}. Asking again."
      github.post("actions/runs/#{id}/rerun-failed-jobs")
      attempt = run["run_attempt"] + 1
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
