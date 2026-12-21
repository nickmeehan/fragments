# frozen_string_literal: true

require "json"

module CI
  module Shards
    TARGET = "FragmentsUITests"
    TEST_CASE = /^\s*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase/
    TEST = /^\s*func\s+(test\w*)\s*\(\s*\)/
    FINISHED = /Test Case '-\[(\w+)\.(\w+) (\w+)\]' (?:passed|failed) \((\d+(?:\.\d+)?) seconds\)/

    module_function

    def tests(directory)
      Dir.glob(File.join(directory, "**", "*.swift")).sort.flat_map do |path|
        test_case = nil
        File.readlines(path, encoding: "UTF-8").filter_map do |line|
          test_case = Regexp.last_match(1) if line =~ TEST_CASE
          "#{TARGET}/#{test_case}/#{Regexp.last_match(1)}" if test_case && line =~ TEST
        end
      end
    end

    def times(text)
      text.lines.filter_map do |line|
        name, seconds = line.split
        [name, seconds.to_f] if seconds
      end.to_h
    end

    def weights(before, accounts)
      known = times(before)
      accounts.flat_map do |account|
        times(account).each_with_index.map do |(name, seconds), index|
          paid_for_the_launch = index.zero?
          seconds = [seconds, known[name]].compact.min if paid_for_the_launch
          "#{name} #{seconds}"
        end
      end
    end

    def finished(output)
      output.scan(FINISHED).map { |target, test_case, test, seconds| "#{target}/#{test_case}/#{test} #{seconds}" }
    end

    def problems(tests, account)
      ran = account.lines.filter_map { |line| line.split.first }
      missed = tests - ran
      repeated = ran.tally.select { |_, count| count > 1 }.keys.sort
      missed.map { |test| "#{test} ran on no Mac" } + repeated.map { |test| "#{test} ran on more than one Mac" }
    end

    def split(tests, count:, times: {})
      known = times.values_at(*tests).compact.sort
      median = known.empty? ? 1.0 : known[known.size / 2]
      weigh = ->(test) { times.fetch(test, median) }
      loads = Array.new(count) { [] }
      tests.sort_by { |test| [-weigh.(test), test] }.each do |test|
        loads.min_by { |load| [load.sum(&weigh), loads.index(load)] } << test
      end
      loads.reject(&:empty?)
    end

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
