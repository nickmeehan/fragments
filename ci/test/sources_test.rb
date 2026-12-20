# frozen_string_literal: true

require "minitest/autorun"

class SourcesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def read(path)
    File.read(File.join(ROOT, path), encoding: "UTF-8")
  end

  def test_nothing_changes_the_process_environment_a_process_starts_with
    swift = %w[Fragments FragmentsCore FragmentsUITests].flat_map { |folder| Dir[File.join(ROOT, folder, "**/*.swift")] }
    changing = swift.select { |path| File.read(path, encoding: "UTF-8").match?(/\b(setenv|unsetenv|putenv)\(/) }
    assert_empty changing.map { |path| path.delete_prefix("#{ROOT}/") },
                 "tests run side by side and the app starts processes off the main thread: hand an action its " \
                 "environment instead"
  end

  def test_check_rex_runs_actions_with_the_path_the_app_gives_them
    login_shell = read("FragmentsCore/Sources/FragmentsCore/LoginShell.swift")
    rex_bin = login_shell[/rexBinDir =(.*?)\n\n/m, 1].scan(/"([^"]*)"/).join
    path_line = login_shell[/pathLine =\s*#"(.*)"#/, 1].sub('\#(rexBinDir)', rex_bin)
    assert_includes read("bin/check-rex"), path_line
  end
end
