# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"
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

  def test_the_checks_main_requires_never_wait_for_a_mac
    %w[lint core].each do |job|
      refute_includes ci.dig("jobs", job, "runs-on"), "macos", "#{job}: main requires it, and a Mac can take an hour to come"
    end
  end

  def test_every_job_that_asks_for_a_mac_is_asked_for_again
    %w[ci.yml release.yml].each do |name|
      jobs = workflow(name)["jobs"]
      asking = jobs.select { |_, job| job["runs-on"].include?("macos") }.keys
      refute_empty asking, name
      assert_empty asking - Array(jobs.dig("again", "needs")), name
      assert_includes jobs.dig("again", "if"), "abandoned", name
    end
  end

  def test_a_run_a_newer_push_replaced_is_left_alone
    assert_equal ["run rerun 7 --failed"], reruns_after("failure")
    assert_empty reruns_after("cancelled")
  end

  def reruns_after(conclusion)
    script = workflow("again.yml").dig("jobs", "again", "steps").last["run"]
    Dir.mktmpdir do |stubs|
      File.write("#{stubs}/gh", "#!/bin/sh\n[ \"$2\" = view ] && echo #{conclusion} || echo \"$@\" >> #{stubs}/asked\n")
      File.chmod(0o755, "#{stubs}/gh")
      out, status = Open3.capture2e({ "PATH" => "#{stubs}:#{ENV["PATH"]}", "RUN" => "7" }, "bash", "-e", "-c", script)
      assert status.success?, out
      File.exist?("#{stubs}/asked") ? File.readlines("#{stubs}/asked", chomp: true) : []
    end
  end

  def test_the_report_waits_longer_than_renders_can_take
    assert_operator ci.dig("jobs", "report", "timeout-minutes"), :>, ci.dig("jobs", "renders", "timeout-minutes")
  end

  def test_releases_queue_rather_than_cancel_each_other
    assert_equal false, workflow("release.yml").dig("concurrency", "cancel-in-progress")
  end

  def test_a_push_to_main_can_release_the_app_exactly_when_it_changes_what_the_app_is_built_from
    project = YAML.load_file(File.join(ROOT, "project.yml"))
    folders = project.dig("targets", "Fragments", "sources") + project["packages"].values
    built_from = folders.map { |folder| "#{folder["path"]}/" }
    watched = workflow("release.yml").dig(true, "push", "paths")
    tracked = `git -C "#{ROOT}" ls-files -z`.split("\0")
    refute_empty tracked
    releasing, quiet = tracked.partition do |path|
      path == "project.yml" || (path.start_with?(*built_from) && !path.start_with?("FragmentsCore/Tests/"))
    end
    assert_empty releasing.reject { |path| watched?(watched, path) }, "release.yml never sees these"
    assert_empty quiet.select { |path| watched?(watched, path) }, "none of these is in the app, and release.yml releases it for them"
  end

  def watched?(globs, path)
    globs.reduce(false) do |seen, glob|
      File.fnmatch?(glob.delete_prefix("!"), path, File::FNM_DOTMATCH) ? !glob.start_with?("!") : seen
    end
  end

  def test_bin_ci_names_every_step_it_has
    script = File.read(File.join(ROOT, "bin/ci"), encoding: "UTF-8")
    steps = script.scan(/^    ([\w-]+)\)/).flatten
    assert_equal steps, script[/its steps: ([\w -]+)"/, 1].split
  end

  DONE_ON_THE_WAY_BY = { "build" => "ui-build" }.freeze

  def test_every_step_bin_ci_has_runs_on_every_pull_request
    named = File.read(File.join(ROOT, "bin/ci"), encoding: "UTF-8")[/its steps: ([\w -]+)"/, 1].split
    always = ci["jobs"].values.reject { |job| job["if"] }.flat_map { |job| job.fetch("steps", []) }.reject { |step| step["if"] }
    ran = always.flat_map { |step| step["run"].to_s.scan(%r{(?<![\w/.-])bin/ci((?:[ \t]+[\w-]+)+)}) }.flatten.flat_map(&:split)
    assert_empty named.map { |step| DONE_ON_THE_WAY_BY.fetch(step, step) } - ran,
                 "a step no pull request runs goes stale unseen"
  end

  NEEDS_A_MAC = %r{\bxcrun\b|\bxcodebuild\b|\bbin/renders\b|\bbin/ci\b.*\b(?:xcodegen|build|ui-build|ui-test)\b|\bsemantic-release$}

  def test_a_job_asks_for_a_mac_only_to_do_what_needs_one
    on_macs = %w[ci.yml release.yml].flat_map { |name| workflow(name)["jobs"].to_a }
                                    .select { |_, job| job["runs-on"].include?("macos") }
    refute_empty on_macs
    idle = on_macs.reject { |_, job| job["steps"].any? { |step| step["run"].to_s.match?(NEEDS_A_MAC) } }
    assert_empty idle.map(&:first), "a Mac can take an hour to come, or never: run it on ubuntu-latest"
  end

  def test_artifacts_of_several_jobs_never_land_on_each_other
    steps = Dir[File.join(ROOT, ".github/workflows/*.yml")].flat_map do |path|
      YAML.load_file(path)["jobs"].values.flat_map { |job| job.fetch("steps", []) }
    end
    steps += Dir[File.join(ROOT, ".github/actions/*/action.yml")].flat_map { |path| YAML.load_file(path).dig("runs", "steps") || [] }
    merging = steps.select { |step| step["uses"].to_s.start_with?("actions/upload-artifact/merge@") }
    fetching = steps.select { |step| step["uses"].to_s.start_with?("actions/download-artifact@") }
    refute_empty merging
    refute_empty fetching
    assert(merging.all? { |step| step.dig("with", "separate-directories") }, "files of one name overwrite each other")
    assert(fetching.none? { |step| step.dig("with", "merge-multiple") }, "files of one name overwrite each other")
  end

  def test_the_report_asks_again_for_a_zip_github_does_not_have_yet
    script = steps("report").filter_map { |step| step["run"] }.find { |run| run.include?("/zip") }
    Dir.mktmpdir do |folder|
      FileUtils.mkdir_p("#{folder}/stubs")
      { "gh" => %([ -e "#{folder}/asked" ] && echo zip && exit 0\ntouch "#{folder}/asked"\necho "HTTP 404" >&2\nexit 1),
        "sleep" => "exit 0", "unzip" => %(grep -qx zip "$2" && touch "#{folder}/unzipped") }.each do |tool, script_of_tool|
        File.write("#{folder}/stubs/#{tool}", "#!/bin/sh\n#{script_of_tool}\n")
        File.chmod(0o755, "#{folder}/stubs/#{tool}")
      end
      environment = { "PATH" => "#{folder}/stubs:#{ENV["PATH"]}", "RUNNER_TEMP" => folder, "ID" => "7", "GITHUB_REPOSITORY" => "o/r" }
      out, status = Open3.capture2e(environment, "bash", "-e", "-c", script, chdir: folder)
      assert status.success? && File.exist?("#{folder}/unzipped"), "a listed artifact can still be a 404 for a moment: #{out}"
    end
  end
end
