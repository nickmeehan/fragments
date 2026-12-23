# frozen_string_literal: true

require "minitest/autorun"
require "yaml"
require_relative "../macs"

class WorkflowTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  MACS_GITHUB_RUNS_AT_ONCE = 5

  def workflow(name)
    YAML.load_file(File.join(ROOT, ".github/workflows", name), aliases: true)
  end

  def ci
    @ci ||= workflow("ci.yml")
  end

  def steps(job)
    ci.dig("jobs", job, "steps")
  end

  def test_the_ui_macs_and_the_renders_mac_fit_in_what_github_runs_at_once
    assert_operator ci.dig("env", "UI_MACS") + 1, :<=, MACS_GITHUB_RUNS_AT_ONCE
  end

  def bin_ci_steps_by_default(arguments)
    script = File.read(File.join(ROOT, "bin/ci"), encoding: "UTF-8")
    script[/^  #{Regexp.escape(arguments)}\) steps=\(([^)]*)\)/, 1].split
  end

  def project_steps(run)
    run.scan(%r{(?<![\w/.-])bin/(ci|renders)(?![\w-])((?:[ \t]+[\w-]+)*)}).flat_map do |script, arguments|
      names = arguments.split
      if script == "renders"
        next [nil, "build", "--against"].include?(names.first) ? [:generate] : []
      end

      names = bin_ci_steps_by_default(names.empty? ? '""' : "--ui") if names.empty? || names == ["--ui"]
      names.filter_map { |name| { "xcodegen" => :generate, "mtimes" => :time }[name] }
    end
  end

  def test_the_project_is_generated_before_its_files_are_timed
    timed = ci["jobs"].transform_values do |job|
      job.fetch("steps", []).filter_map { |step| step["run"] }.flat_map { |run| project_steps(run) }
    end
    timed = timed.select { |_, order| order.include?(:time) }
    refute_empty timed
    timed.each do |job, order|
      next unless order.include?(:generate)

      assert_operator order.index(:generate), :<, order.index(:time),
                      "#{job}: xcodegen writes the project anew, so it runs before mtimes times the files; " \
                      "once it has, --use-cache leaves the project be (#{order.join(" ")})"
    end
  end

  def test_the_report_waits_for_the_artifact_renders_keeps
    kept = steps("renders").filter_map do |step|
      step.dig("with", "name") if step["uses"].to_s.start_with?("actions/upload-artifact")
    end
    waited = steps("report").map { |step| step["run"].to_s }.join("\n")
    assert_includes kept, "renders"
    assert_includes waited, "artifacts?name=renders"
    assert_includes waited, 'select(.name == "renders")'
  end

  def test_every_job_on_ubuntu_that_answers_for_a_mac_is_known_to_what_asks_again
    answering = ci["jobs"].select { |_, job| job["runs-on"] == "ubuntu-latest" }.keys
    assert_equal Macs::ANSWER_FOR_OTHER_JOBS, answering
  end

  def test_the_jobs_that_open_the_app_ask_the_same_macs_and_github_first
    asked = %w[build ui-tests renders].map { |job| ci.dig("jobs", job, "runs-on") }
    assert_equal 1, asked.uniq.size
    assert_equal "macos-latest", Macs::LADDER.first
  end

  def test_the_report_waits_longer_than_renders_can_take
    assert_operator ci.dig("jobs", "report", "timeout-minutes"), :>, ci.dig("jobs", "renders", "timeout-minutes")
  end

  def test_releases_queue_rather_than_cancel_each_other
    assert_equal false, workflow("release.yml").dig("concurrency", "cancel-in-progress")
  end

  def test_a_change_to_anything_the_app_is_built_from_can_release_it
    project = YAML.load_file(File.join(ROOT, "project.yml"))
    folders = project.dig("targets", "Fragments", "sources") + project["packages"].values
    built_from = folders.map { |folder| "#{folder["path"]}/a.swift" } + ["project.yml"]
    watched = workflow("release.yml").dig(true, "push", "paths")
    built_from.each { |path| assert watched.any? { |glob| File.fnmatch?(glob, path) }, "release.yml never sees #{path}" }
  end

  def test_bin_ci_names_every_step_it_has
    script = File.read(File.join(ROOT, "bin/ci"), encoding: "UTF-8")
    steps = script.scan(/^    ([\w-]+)\)/).flatten
    assert_equal steps, script[/its steps: ([\w -]+)"/, 1].split
  end
end
