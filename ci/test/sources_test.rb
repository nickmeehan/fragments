# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "yaml"

class SourcesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def read(path)
    File.read(File.join(ROOT, path), encoding: "UTF-8")
  end

  def app_sources_matching(pattern)
    Dir[File.join(ROOT, "Fragments", "**/*.swift")].sort.flat_map do |path|
      source = File.read(path, encoding: "UTF-8")
      source.to_enum(:scan, pattern).map { "#{path.delete_prefix("#{ROOT}/")}: #{Regexp.last_match[0]}" }
    end
  end

  def test_nothing_asks_is_key_window_which_a_non_activating_panel_answers_false_while_the_app_is_inactive
    assert_empty app_sources_matching(/\bisKeyWindow\b/),
                 "ask the event which window it is for (event.window === panel), as the panel's key monitor does"
  end

  def test_nothing_quits_another_app_by_apple_event_which_needs_a_privacy_grant
    terminating = app_sources_matching(/[\w$.?!]*\.terminate\(\s*\)|\bforceTerminate\(/)
    assert_empty terminating.reject { |found| found.match?(/[\s.]process\.terminate\(\s*\)\z/) },
                 "NSRunningApplication's terminate() and forceTerminate() send an Apple Event: kill(pid, SIGTERM) " \
                 "needs no grant, and a Process is stopped as `process.terminate()`"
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

  def test_what_every_action_imports_builds_alone_on_foundation
    assert_match(/\.target\(name: "FragmentsAction"\)/, read("FragmentsCore/Package.swift"),
                 "FragmentsAction is a target with no dependencies")
    sources = Dir[File.join(ROOT, "FragmentsCore/Sources/FragmentsAction/**/*.swift")]
    imports = sources.flat_map { |path| File.read(path, encoding: "UTF-8").scan(/^\s*(?:@\w+\s+)?import\s+(\w+)/) }
    assert_equal ["Foundation"], imports.flatten.uniq,
                 "the app ships FragmentsAction as source and compiles it with the user's swiftc, so it builds alone"
  end

  def swift_in(*folders)
    folders.flat_map { |folder| Dir[File.join(ROOT, folder, "**/*.swift")] }.sort
  end

  def test_core_decides_and_imports_nothing_that_draws_or_presses_keys
    sources = swift_in("FragmentsCore/Sources/FragmentsCore", "FragmentsCore/Actions", "FragmentsCore/Dictation")
    imports = sources.flat_map { |path| File.read(path, encoding: "UTF-8").scan(/^\s*(?:@\w+\s+)?import\s+(\w+)/) }
    assert_empty imports.flatten.uniq - %w[Foundation FoundationNetworking Observation FragmentsAction],
                 "Core runs under swift test without a window: return an AppModel.Command and let the app perform it"
  end

  def test_only_the_shell_starts_a_process
    starting = app_sources_matching(/\bProcess\(\)/).reject { |found| found.start_with?("Fragments/Shell.swift:") }
    assert_empty starting, "start it with Shell.run, which gives it the user's login-shell PATH"
  end

  def test_nothing_opts_out_of_strict_concurrency
    opting_out = swift_in("Fragments", "FragmentsCore", "FragmentsUITests").select do |path|
      File.read(path, encoding: "UTF-8").match?(/@unchecked\b|nonisolated\(unsafe\)/)
    end
    assert_empty opting_out.map { |path| path.delete_prefix("#{ROOT}/") },
                 "a value crossed an isolation boundary: make it Sendable, or keep the work on the main actor"
  end

  def test_fragments_depends_on_nothing_beyond_apple_s_frameworks
    refute_match(/\.package\(/, read("FragmentsCore/Package.swift"), "every dependency is an upgrade burden")
    packages = YAML.safe_load(read("project.yml")).fetch("packages")
    assert_equal({ "FragmentsCore" => { "path" => "FragmentsCore" } }, packages,
                 "every dependency is an upgrade burden")
  end

  def test_the_ui_tests_launch_the_app_one_way_away_from_the_user_s_data
    launching = swift_in("FragmentsUITests").select do |path|
      File.read(path, encoding: "UTF-8").include?("XCUIApplication()")
    end
    assert_equal 1, launching.size, "launch the app where the other tests do, so it gets the same environment"
    setup = File.read(launching.first, encoding: "UTF-8")
    %w[FRAGMENTS_DIR FRAGMENTS_NO_DICTATION FRAGMENTS_CHOICES_IN_MEMORY FRAGMENTS_REX FRAGMENTS_OPEN].each do |variable|
      assert_includes setup, "launchEnvironment[\"#{variable}\"]",
                      "without #{variable} a UI test reaches the user's fragments, preferences, dictation, Rex or apps"
    end
  end

  def test_the_privacy_policy_lists_every_event_and_kind_the_app_sends
    usage = read("FragmentsCore/Sources/FragmentsCore/Usage.swift")
    events = usage[/var name: String \{(.*?)\n    \}/m, 1].scan(/"([^"]+)"/).flatten
    kinds = usage[/enum Kind: String, Sendable \{\s*case ([^\n]+)/, 1].split(/,\s*/)
    listed = read("site/privacy/index.html")[%r{<h3>App usage</h3>.*?<ul>(.*?)</ul>}m, 1].scan(%r{<li>.*?</li>}m)
    named = listed.to_h { |item| [item[%r{\A<li><code>([^<]+)</code>}, 1], item.scan(%r{<code>([^<]+)</code>}).flatten.drop(1)] }
    assert_equal events.sort, named.keys.sort, "site/privacy/ lists by name every event Usage sends"
    assert_equal kinds.sort, named.fetch("fragment_create").sort, "site/privacy/ names every kind fragment_create says"
  end

  def test_no_network_session_keeps_a_cookie_a_server_could_tell_one_mac_by
    assert_empty app_sources_matching(/\bURLSession\.shared\b/), "the shared session saves cookies to disk"
    assert_equal app_sources_matching(/\bURLSessionConfiguration\.\w+/).size,
                 app_sources_matching(/\.httpCookieStorage = nil\b/).size,
                 "a session of the app's own sets httpCookieStorage = nil, or it keeps cookies until the app quits"
  end

  def test_crash_reports_skip_the_version_a_build_has_until_a_release_sets_one
    unreleased = read("FragmentsCore/Sources/FragmentsCore/Crash.swift")[/unreleasedVersion = "([^"]+)"/, 1]
    assert_equal [unreleased], read("project.yml").scan(/MARKETING_VERSION: "([^"]+)"/).flatten.uniq,
                 "a Debug build crashes as project.yml's version, and the release app must not send it"
    assert_match(/MARKETING_VERSION="\$version"/, read("bin/build-release"), "a release sets its own version")
  end

  def test_nothing_reads_keys_in_a_way_that_needs_a_privacy_grant
    assert_empty app_sources_matching(/\baddGlobalMonitorForEvents\b|\bCGEventTapCreate\w*|\bIOHIDManager\w*/),
                 "hotkeys are Carbon's RegisterEventHotKey, which needs no Accessibility or Input Monitoring grant"
  end

  def all_swift_but_fixtures
    paths = `git -C "#{ROOT}" ls-files -co --exclude-standard -- "*.swift"`.split("\n")
    paths.select { |path| !path.start_with?("fixtures/") && File.exist?(File.join(ROOT, path)) }
  end

  def structs_in_the_app
    swift_in("Fragments").flat_map do |path|
      File.read(path, encoding: "UTF-8").scan(/^(?:private |fileprivate )?struct (\w+)[^\n]*\{\n(.*?)^\}/m)
    end
  end

  def test_the_linter_reads_every_swift_file_and_forbids_what_can_crash_the_app
    linted = read("bin/ci")[/^swift_sources=\(([^)]*)\)/, 1].split
    refute_empty linted
    unread = all_swift_but_fixtures.reject { |path| linted.any? { |folder| path.start_with?("#{folder}/") } }
    assert_equal ["FragmentsCore/Package.swift"], unread, "add the folder to swift_sources in bin/ci"
    on = JSON.parse(read(".swift-format")).fetch("rules")
    %w[NeverForceUnwrap NeverUseForceTry NeverUseImplicitlyUnwrappedOptionals].each do |rule|
      assert on[rule], "#{rule} keeps a value from outside, like a session's id, from crashing what reads it"
    end
  end

  def test_a_key_the_app_took_is_never_handed_back_to_appkit_which_beeps
    refute_empty app_sources_matching(/addLocalMonitorForEvents/)
    assert_empty app_sources_matching(/\?\?\s*event\b|->\s*NSEvent\?/),
                 "nil means both `swallow it` and `no self`: say which with KeyRouting, and switch over it"
  end

  def test_the_first_thing_a_launch_does_is_quit_the_other_copies
    first = read("Fragments/AppDelegate.swift")[/func applicationDidFinishLaunching\([^)]*\) \{\n\s*([^\n]+)/, 1]
    assert_equal "quitOtherCopies()", first, "two copies fight over the hotkeys: the other goes before any is registered"
  end

  def test_a_panel_that_never_activates_the_app_stays_up_while_the_app_is_inactive
    panels = app_sources_matching(/\.nonactivatingPanel\b/)
    refute_empty panels
    assert_equal panels.size, app_sources_matching(/\.hidesOnDeactivate = false\b/).size,
                 "an NSPanel hides while its app is inactive, which this app always is"
  end

  def test_a_field_asks_for_focus_until_it_sticks
    focusing = structs_in_the_app.select { |_, body| body.include?("@FocusState") }
    refute_empty focusing
    focusing.each do |name, body|
      states = body.scan(/@FocusState[^\n]*\bvar (\w+)/).flatten
      states.each do |state|
        assert_includes body, "AsksForFocusUntilItSticks(focused: $#{state}", "#{name}: SwiftUI can drop a single ask"
        refute_match(/(?<![\w.])(?:self\.)?#{state}(?:\.wrappedValue)? = /, body, "#{name}: SwiftUI can drop a single ask")
      end
    end
  end

  def test_a_field_never_takes_the_place_of_the_text_it_edits_which_moves_its_row
    refute_empty app_sources_matching(/\bTextField\(/)
    either_or = /(?=^( *)(?:\} else )?if [^\n]*\{\n\s*(\w+)\((?:(?!^\1\}).)*^\1\} else \{\n\s*(\w+)\()/m
    swaps = swift_in("Fragments").select do |path|
      File.read(path, encoding: "UTF-8").scan(either_or).any? { |_, one, other| [one, other].sort == %w[Text TextField] }
    end
    assert_empty swaps.map { |path| File.basename(path) }, "lay the field over the text with EditedInPlace"
  end

  def test_an_icon_only_known_at_run_time_has_a_width_of_its_own
    icons = swift_in("Fragments").flat_map do |path|
      File.read(path, encoding: "UTF-8").scan(/Image\(systemName: (?!")[^)]*\)(?:\s*\.\w+(?:\([^()]*\))?)*/)
    end
    refute_empty icons
    assert_empty icons.reject { |icon| icon.match?(/\.frame\(width: \w+\)/) },
                 "symbols differ in width, so the text after them stops lining up from row to row"
  end

  def test_usage_waits_for_the_mac_to_be_online
    sending = swift_in("Fragments").map { |path| File.read(path, encoding: "UTF-8") }
                                   .select { |source| source.match?(/extension Usage\b/) && source.include?("URLSession") }
    refute_empty sending
    sending.each do |source|
      assert_equal source.scan(/URLSessionConfiguration\.\w+/).size,
                   source.scan(/\.waitsForConnectivity = true\b/).size, "without it, what happens offline is lost"
    end
  end

  def test_a_program_s_output_is_read_while_it_runs
    waiting = all_swift_but_fixtures.reject { |path| path.include?("Tests/") }.flat_map do |path|
      read(path).split(/^(?= *(?:[\w@]+ )*func )/).select { |code| code.include?("Pipe()") && code.include?("waitUntilExit()") }
                .map { |code| [path, code] }
    end
    assert_operator waiting.size, :>=, 3, "Shell, Rex and what opens a link start a program and wait for it"
    late = waiting.reject do |_, code|
      read_at = code.index(/\breadDataToEndOfFile\(\)|\breadToEnd\(\)|\breadWhileItRuns\(/)
      read_at && read_at < code.index(/\bwaitUntilExit\(\)|\bisRunning\b/)
    end
    assert_empty late.map { |path, code| "#{path}: #{code[/func \w+/]}" },
                 "a pipe holds 64 KB: past that the program waits for a reader, and a reader who waits for it never comes"
  end

  def test_the_tour_draws_nothing_until_the_app_is_at_rest_and_says_so_if_it_never_is
    tour = read("Fragments/Snapshot.swift")
    unsettled = read("Fragments/ActionHost.swift").scan(/^    var (is\w+ing): Bool\b/).flatten
    refute_empty unsettled
    before_pictures = tour[/func run\(\) async throws \{\n        guard ProcessInfo.*?saveProfile\("launch"\)/m]
    settled = "#{before_pictures}\n#{tour[/func actionsSettled\(\).*?^    \}/m]}"
    unsettled.each do |flag|
      assert_match(/for _ in [^\n]* where ActionHost\.shared\.#{flag}\b/, settled, "wait for #{flag} before a picture")
      assert_match(/guard !ActionHost\.shared\.#{flag} else \{\s*throw\b/, settled, "a wait that runs out stops the tour")
    end
  end

  def test_the_tour_lets_a_scroll_bar_fade_before_it_draws_a_list_that_scrolls
    scrolling = app_sources_matching(/picture\("[\w-]+-long"[^\n]*\)/)
    refute_empty scrolling, "name a picture of a list that scrolls …-long"
    assert_empty scrolling.reject { |picture| picture.match?(/after: \.seconds\([2-9]\)/) },
                 "a scroll bar stays about a second after the list moves, then fades: draw once it's gone"
  end

  def test_a_relaunched_ui_test_opens_a_row_only_once_its_action_is_listed
    relaunches = swift_in("FragmentsUITests").flat_map do |path|
      File.read(path, encoding: "UTF-8").scan(/^ +app = (launch\w*\([^\n]*\))\n(.*?)(?=^ +app = |^    \}$)/m)
    end
    refute_empty relaunches
    early = relaunches.select { |launch, after| launch.start_with?("launch(") && after.include?("typeKey(.return") }
    assert_empty early.map(&:first), "↩ does nothing until the row's action has compiled: launchList(listing:) waits for it"
  end
end
