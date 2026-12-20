# frozen_string_literal: true

require "minitest/autorun"
require "yaml"

class WorkflowTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  MACS_GITHUB_RUNS_AT_ONCE = 5

  def workflow(name)
    YAML.load_file(File.join(ROOT, ".github/workflows", name))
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

  def test_the_project_is_generated_before_its_files_are_timed
    runs = ci["jobs"].values.flat_map { |job| job.fetch("steps", []) }.filter_map { |step| step["run"] }
    both = runs.map { |run| run[%r{bin/ci ([\w -]+)}, 1].to_s.split }.select { |names| names.include?("mtimes") }
    refute_empty both
    both.each do |names|
      next unless names.include?("xcodegen")

      assert_operator names.index("xcodegen"), :<, names.index("mtimes"), names.join(" ")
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

  def test_the_report_waits_longer_than_renders_can_take
    assert_operator ci.dig("jobs", "report", "timeout-minutes"), :>, ci.dig("jobs", "renders", "timeout-minutes")
  end

  def test_releases_queue_rather_than_cancel_each_other
    assert_equal false, workflow("release.yml").dig("concurrency", "cancel-in-progress")
  end

  def test_bin_ci_names_every_step_it_has
    script = File.read(File.join(ROOT, "bin/ci"), encoding: "UTF-8")
    steps = script.scan(/^    ([\w-]+)\)/).flatten
    assert_equal steps, script[/its steps: ([\w -]+)"/, 1].split
  end
end
