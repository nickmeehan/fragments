# frozen_string_literal: true

# The benchmark's driver, and temporary like the rest of this folder. One job builds one implementation of the report
# (ruby, python, js, ts, go or rust) from cold, runs it several times on what a real tour left, checks that it wrote
# what the renders job's own Ruby wrote, and keeps the times:
#   ruby renders/bench/run.rb TOOL INPUT OUT [ROUND]
# INPUT is the renders folder of a finished run: head/, base/, coverage/*.json and the Ruby's renders.json,
# summary.md, variants.md and report/report.md. Then, over every job's result.json under a folder, the table:
#   ruby renders/bench/run.rb --summary RESULTS

require "fileutils"
require "json"

ROOT = File.expand_path("../..", __dir__)
HERE = __dir__
RUNS = 5
TOOLS = %w[ruby python js ts go rust].freeze

def milliseconds
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  yield
  ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000).round
end

def said(*command)
  IO.popen(command, err: File::NULL, &:read).to_s.strip
rescue SystemCallError
  ""
end

# How to build a tool (nil when there is nothing to build), how to run it, and what it is.
def tool(name, out)
  case name
  when "ruby"
    { run: ["ruby", File.join(ROOT, "renders", "report.rb")], version: said("ruby", "--version") }
  when "python"
    { run: ["python3", File.join(HERE, "python", "report.py"), "--root", ROOT], version: said("python3", "--version") }
  when "js"
    { run: ["node", File.join(HERE, "js", "report.mjs"), "--root", ROOT], version: "node #{said("node", "--version")}" }
  when "ts"
    # Node runs the TypeScript itself, taking the types out as it loads the file: nothing to build or install.
    { run: ["node", "--experimental-strip-types", "--disable-warning=ExperimentalWarning",
            File.join(HERE, "ts", "report.ts"), "--root", ROOT],
      version: "node #{said("node", "--version")}" }
  when "go"
    binary = File.join(out, "report-go")
    { build: ["go", "build", "-o", binary, "."], in: File.join(HERE, "go"), run: [binary, "--root", ROOT],
      version: said("go", "version") }
  when "rust"
    { build: ["cargo", "build", "--release", "--quiet"], in: File.join(HERE, "rust"),
      run: [File.join(HERE, "rust", "target", "release", "report"), "--root", ROOT],
      version: said("rustc", "--version") }
  else abort "usage: ruby renders/bench/run.rb #{TOOLS.join("|")} INPUT OUT [ROUND]"
  end
end

# A fresh copy of what the tour left, without what a report wrote there.
def fresh(input, work)
  FileUtils.rm_rf(work)
  FileUtils.mkdir_p(work)
  %w[head base coverage].each do |folder|
    FileUtils.cp_r(File.join(input, folder), work) if File.directory?(File.join(input, folder))
  end
end

# What differs between what this run wrote and what the renders job's Ruby wrote: file names, none when it is the same.
def differences(input, work)
  texts = %w[summary.md variants.md report/report.md].reject do |file|
    File.exist?(File.join(input, file)) == File.exist?(File.join(work, file)) &&
      (!File.exist?(File.join(input, file)) || File.binread(File.join(input, file)) == File.binread(File.join(work, file)))
  end
  same = JSON.parse(File.read(File.join(input, "renders.json"))) == JSON.parse(File.read(File.join(work, "renders.json")))
  same ? texts : texts + ["renders.json"]
end

def measure(name, input, out, round)
  FileUtils.mkdir_p(out)
  out = File.expand_path(out)
  tool = tool(name, out)
  against = JSON.parse(File.read(File.join(input, "renders.json")))["against"]
  build = tool[:build] ? milliseconds { system(*tool[:build], chdir: tool[:in], exception: true) } : 0
  work = File.join(out, "work")
  runs = Array.new(RUNS) do
    fresh(input, work)
    milliseconds { system(*tool[:run], work, *(against ? ["--against", against] : []), out: File::NULL) }
  end
  differs = differences(input, work)
  result = {
    "tool" => name, "round" => round.to_i, "build_ms" => build, "run_ms" => runs, "differs" => differs,
    "version" => tool[:version], "machine" => said("sysctl", "-n", "machdep.cpu.brand_string"),
    "cores" => said("sysctl", "-n", "hw.ncpu")
  }
  File.write(File.join(out, "result.json"), JSON.pretty_generate(result) + "\n")
  puts "#{name}: build #{build} ms, runs #{runs.join(", ")} ms, #{differs.empty? ? "same output as the Ruby" : "DIFFERS in #{differs.join(", ")}"}"
  puts tool[:version]
  exit 1 unless differs.empty?
end

def middle(numbers)
  sorted = numbers.sort
  sorted.size.odd? ? sorted[sorted.size / 2] : ((sorted[sorted.size / 2 - 1] + sorted[sorted.size / 2]) / 2.0).round
end

def spread(numbers)
  numbers.empty? ? "–" : "#{middle(numbers)} (#{numbers.min}–#{numbers.max})"
end

def summary(folder)
  results = Dir.glob(File.join(folder, "**", "result.json")).map { |path| JSON.parse(File.read(path)) }
  by_tool = results.group_by { |result| result["tool"] }
  lines = ["## The report step in Ruby, Python, JavaScript, TypeScript, Go and Rust", ""]
  lines << "Milliseconds: the middle value, then the lowest and highest. Each job is a fresh runner: one build from " \
           "cold, then #{RUNS} runs on the same real input. \"Build + run\" is what one CI run would pay."
  lines << "" << "| | Jobs | Build | Run (every run) | Build + first run | Output |" << "| --- | --- | --- | --- | --- | --- |"
  TOOLS.each do |name|
    jobs = by_tool.fetch(name, [])
    whole = jobs.map { |job| job["build_ms"] + job["run_ms"].first }
    output = jobs.empty? ? "–" : jobs.all? { |job| job["differs"].empty? } ? "same as the Ruby's" : "**differs**"
    lines << "| #{name} | #{jobs.size} | #{spread(jobs.map { |job| job["build_ms"] })} | " \
             "#{spread(jobs.flat_map { |job| job["run_ms"] })} | #{spread(whole)} | #{output} |"
  end
  lines << "" << "| Round | #{TOOLS.map { |name| "#{name}: build + first run" }.join(" | ")} | Fastest |"
  lines << "| --- | #{TOOLS.map { "---" }.join(" | ")} | --- |"
  wins = Hash.new(0)
  results.map { |result| result["round"] }.uniq.sort.each do |round|
    whole = TOOLS.to_h do |name|
      job = by_tool.fetch(name, []).find { |candidate| candidate["round"] == round }
      [name, job && job["build_ms"] + job["run_ms"].first]
    end
    fastest = whole.compact.min_by(&:last)&.first
    wins[fastest] += 1 if fastest
    lines << "| #{round} | #{TOOLS.map { |name| whole[name] || "–" }.join(" | ")} | #{fastest} |"
  end
  lines << "" << "Fastest, build and run together: #{TOOLS.map { |name| "#{name} in #{wins[name]}" }.join(", ")} rounds."
  run_only = TOOLS.to_h { |name| [name, by_tool.fetch(name, []).flat_map { |job| job["run_ms"] }] }.reject { |_, runs| runs.empty? }
  lines << "Fastest, the run alone: #{run_only.min_by { |_, runs| middle(runs) }&.first}."
  lines << "" << results.map { |result| result["version"] }.uniq.sort.map { |version| "- `#{version}`" }
  lines << "- #{results.map { |result| "#{result["machine"]}, #{result["cores"]} cores" }.uniq.join("; ")}"
  puts lines.join("\n")
end

if ARGV.first == "--summary"
  summary(ARGV.fetch(1) { abort "usage: ruby renders/bench/run.rb --summary RESULTS" })
else
  name, input, out, round = ARGV
  abort "usage: ruby renders/bench/run.rb #{TOOLS.join("|")} INPUT OUT [ROUND]" unless input && out
  measure(name, File.expand_path(input), out, round)
end
