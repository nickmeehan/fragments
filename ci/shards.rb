# frozen_string_literal: true

require "json"

module CI
  # How CI's UI tests are split over Macs. Each Mac runs some of the tests; together they run every test once.
  #
  # The tests come from the test files and their weights from how long each took in an earlier run. The longest
  # goes first, each to the Mac with the least to do so far. Every Mac but the last is told which tests to run. The
  # last is told which to leave out, so a test this file didn't find still runs there, and none is ever missed.
  # Afterwards the Macs' own accounts of what they ran are held against the test files: every test, on one Mac.
  module Shards
    TARGET = "FragmentsUITests"
    TEST_CASE = /^\s*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase/
    TEST = /^\s*func\s+(test\w*)\s*\(\s*\)/
    # What xcodebuild prints as a test ends.
    FINISHED = /Test Case '-\[(\w+)\.(\w+) (\w+)\]' (?:passed|failed) \((\d+(?:\.\d+)?) seconds\)/

    module_function

    # Every test in the Swift files under `directory`, as xcodebuild names it: FragmentsUITests/Class/test.
    def tests(directory)
      Dir.glob(File.join(directory, "**", "*.swift")).sort.flat_map do |path|
        test_case = nil
        File.readlines(path, encoding: "UTF-8").filter_map do |line|
          test_case = Regexp.last_match(1) if line =~ TEST_CASE
          "#{TARGET}/#{test_case}/#{Regexp.last_match(1)}" if test_case && line =~ TEST
        end
      end
    end

    # The seconds each test took, read from lines of "name seconds"; the last line for a name wins.
    def times(text)
      text.lines.filter_map do |line|
        name, seconds = line.split
        [name, seconds.to_f] if seconds
      end.to_h
    end

    # How long each test takes, for the next run's split, from each Mac's account of this run (its "name seconds"
    # lines, in the order it ran them) and the times the split before had. A Mac's first test also paid for that Mac's
    # first launch of the app, seconds it would carry to whichever Mac it ran on next: it keeps the time it had before,
    # when that was less.
    def weights(before, accounts)
      known = times(before)
      accounts.flat_map do |account|
        times(account).each_with_index.map do |(name, seconds), index|
          seconds = [seconds, known[name]].compact.min if index.zero?
          "#{name} #{seconds}"
        end
      end
    end

    # The "name seconds" lines for every test that finished in what xcodebuild printed.
    def finished(output)
      output.scan(FINISHED).map { |target, test_case, test, seconds| "#{target}/#{test_case}/#{test} #{seconds}" }
    end

    # What is wrong with the Macs' account of a run, one line each: a test none of them ran, a test more than one
    # did. `account` is their "name seconds" lines together. Empty when every test ran once.
    def problems(tests, account)
      ran = account.lines.filter_map { |line| line.split.first }
      missed = tests - ran
      repeated = ran.tally.select { |_, count| count > 1 }.keys.sort
      missed.map { |test| "#{test} ran on no Mac" } + repeated.map { |test| "#{test} ran on more than one Mac" }
    end

    # The tests over `count` Macs: one list of names for each Mac that has any. A test with no time yet counts as
    # an ordinary one, the middle of those that have.
    def split(tests, count:, times: {})
      known = times.values_at(*tests).compact.sort
      ordinary = known.empty? ? 1.0 : known[known.size / 2]
      weigh = ->(test) { times.fetch(test, ordinary) }
      loads = Array.new(count) { [] }
      tests.sort_by { |test| [-weigh.(test), test] }.each do |test|
        loads.min_by { |load| [load.sum(&weigh), loads.index(load)] } << test
      end
      loads.reject(&:empty?)
    end

    # What each Mac's job is given: its place, and the tests as xcodebuild's arguments. The last runs everything
    # but the others' tests.
    def matrix(tests, count:, times: {})
      loads = split(tests, count: count, times: times)
      loads = [[]] if loads.empty?
      loads.each_with_index.map do |load, index|
        arguments =
          if index == loads.size - 1
            ["-only-testing:#{TARGET}", *loads[0...index].flatten.sort.map { |test| "-skip-testing:#{test}" }]
          else
            load.sort.map { |test| "-only-testing:#{test}" }
          end
        { "name" => "#{index + 1}/#{loads.size}", "tests" => arguments.join(" ") }
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  usage = "usage: ruby ci/shards.rb split COUNT [TIMES] | times LOG... | check TIMES | weights BEFORE ACCOUNT..."
  directory = File.expand_path("../FragmentsUITests", __dir__)
  case ARGV.shift
  when "split"
    count = Integer(ARGV.shift || abort(usage))
    times = ARGV[0] && File.exist?(ARGV[0]) ? CI::Shards.times(File.read(ARGV[0], encoding: "UTF-8")) : {}
    puts JSON.generate(CI::Shards.matrix(CI::Shards.tests(directory), count: count, times: times))
  when "times"
    puts ARGV.flat_map { |log| CI::Shards.finished(File.read(log, encoding: "UTF-8").scrub) }
  when "weights"
    before = ARGV.shift || abort(usage)
    before = File.exist?(before) ? File.read(before, encoding: "UTF-8") : ""
    puts CI::Shards.weights(before, ARGV.map { |account| File.read(account, encoding: "UTF-8") })
  when "check"
    tests = CI::Shards.tests(directory)
    problems = CI::Shards.problems(tests, File.read(ARGV[0] || abort(usage), encoding: "UTF-8"))
    abort problems.join("\n") unless problems.empty?
    puts "Every UI test ran, each on one Mac: #{tests.size}"
  else
    abort usage
  end
end
