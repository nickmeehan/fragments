# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../shards"

class ShardsTest < Minitest::Test
  Shards = CI::Shards

  def test_finds_every_test_under_its_class
    Dir.mktmpdir do |folder|
      File.write("#{folder}/FlowTests.swift", <<~SWIFT)
        final class FlowTests: XCTestCase {
            private func launch() {}
            func testKeep() throws {}
            func testList() {}
            // func helper(test: Int) {}
        }
        class OtherTests : XCTestCase {
            func testHotkey() throws {}
        }
      SWIFT
      assert_equal(
        ["FragmentsUITests/FlowTests/testKeep", "FragmentsUITests/FlowTests/testList",
         "FragmentsUITests/OtherTests/testHotkey"],
        Shards.tests(folder))
    end
  end

  def test_the_real_test_files_have_tests
    tests = Shards.tests(File.expand_path("../../FragmentsUITests", __dir__))
    assert_operator tests.size, :>=, 11
    assert_includes tests, "FragmentsUITests/CaptureFlowTests/testKeepWritesMarkdown"
  end

  def test_the_longest_tests_go_to_different_macs
    times = { "T/A/slow" => 40.0, "T/A/long" => 30.0, "T/A/b" => 9.0, "T/A/c" => 8.0, "T/A/d" => 7.0 }
    loads = Shards.split(times.keys, count: 2, times: times)
    assert_equal [["T/A/slow", "T/A/d"], ["T/A/long", "T/A/b", "T/A/c"]], loads
  end

  def test_a_test_with_no_time_counts_as_an_ordinary_one
    times = { "T/A/slow" => 40.0, "T/A/b" => 10.0, "T/A/c" => 2.0 }
    loads = Shards.split(["T/A/slow", "T/A/b", "T/A/c", "T/A/new"], count: 2, times: times)
    assert_equal [["T/A/slow"], ["T/A/b", "T/A/new", "T/A/c"]], loads
  end

  def test_without_times_every_mac_gets_its_share
    loads = Shards.split(%w[T/A/a T/A/b T/A/c T/A/d T/A/e], count: 2)
    assert_equal [%w[T/A/a T/A/c T/A/e], %w[T/A/b T/A/d]], loads
  end

  def test_the_last_mac_runs_everything_the_others_do_not
    matrix = Shards.matrix(%w[T/A/a T/A/b T/A/c], count: 2)
    assert_equal(
      [{ "name" => "1/2", "tests" => "-only-testing:T/A/a -only-testing:T/A/c" },
       { "name" => "2/2", "tests" => "-only-testing:FragmentsUITests -skip-testing:T/A/a -skip-testing:T/A/c" }],
      matrix)
  end

  def test_every_test_runs_on_exactly_one_mac
    tests = (1..11).map { |index| "T/A/test#{index}" }
    times = tests.each_with_index.to_h { |test, index| [test, (index * 7) % 13 + 1.0] }
    matrix = Shards.matrix(tests, count: 4, times: times)
    named = matrix[0...-1].flat_map { |shard| shard["tests"].scan(/-only-testing:(\S+)/).flatten }
    skipped = matrix.last["tests"].scan(/-skip-testing:(\S+)/).flatten
    assert_equal named.sort, skipped.sort, "the last Mac leaves out exactly what the others run"
    assert_equal named.uniq, named, "no test is named twice"
    assert_operator (tests - named).size, :>=, 1, "the last Mac has tests of its own"
  end

  def test_more_macs_than_tests_leaves_none_idle
    matrix = Shards.matrix(%w[T/A/a T/A/b], count: 4)
    assert_equal ["1/2", "2/2"], matrix.map { |shard| shard["name"] }
    assert_equal "-only-testing:FragmentsUITests -skip-testing:T/A/a", matrix.last["tests"]
  end

  def test_no_tests_found_still_runs_the_whole_target
    assert_equal [{ "name" => "1/1", "tests" => "-only-testing:FragmentsUITests" }], Shards.matrix([], count: 4)
  end

  def test_a_run_where_every_test_ran_once_has_no_problems
    account = "T/A/a 3.0\nT/A/b 4.5\nT/A/found.only.by.xcodebuild 1.0\n"
    assert_empty Shards.problems(%w[T/A/a T/A/b], account)
  end

  def test_a_test_no_mac_ran_and_one_two_macs_ran_are_problems
    account = "T/A/a 3.0\nT/A/c 2.0\nT/A/a 3.1\n"
    assert_equal(
      ["T/A/b ran on no Mac", "T/A/a ran on more than one Mac"],
      Shards.problems(%w[T/A/a T/A/b T/A/c], account))
  end

  def test_a_macs_first_test_keeps_its_time_from_before_when_that_was_less
    before = "T/A/a 2.0\nT/A/b 9.0\nT/A/c 3.0\n"
    accounts = ["T/A/a 8.5\nT/A/d 4.0\n", "T/A/b 12.0\nT/A/c 7.0\n", "T/A/new 6.0\n"]
    assert_equal(
      ["T/A/a 2.0", "T/A/d 4.0", "T/A/b 9.0", "T/A/c 7.0", "T/A/new 6.0"],
      Shards.weights(before, accounts))
  end

  def test_without_times_from_before_every_test_keeps_this_runs
    assert_equal(["T/A/a 8.5", "T/A/b 1.5"], Shards.weights("", ["T/A/a 8.5\nT/A/b 1.5\n"]))
  end

  def test_reads_how_long_each_test_took
    output = <<~LOG
      Test Case '-[FragmentsUITests.CaptureFlowTests testKeepWritesMarkdown]' started.
      Test Case '-[FragmentsUITests.CaptureFlowTests testKeepWritesMarkdown]' passed (9.635 seconds).
      Test Case '-[FragmentsUITests.CaptureFlowTests testRexStartsASession]' failed (31.859 seconds).
    LOG
    lines = Shards.finished(output)
    assert_equal(
      ["FragmentsUITests/CaptureFlowTests/testKeepWritesMarkdown 9.635",
       "FragmentsUITests/CaptureFlowTests/testRexStartsASession 31.859"],
      lines)
    assert_equal(
      { "FragmentsUITests/CaptureFlowTests/testKeepWritesMarkdown" => 9.635,
        "FragmentsUITests/CaptureFlowTests/testRexStartsASession" => 31.859 },
      Shards.times(lines.join("\n")))
  end
end
