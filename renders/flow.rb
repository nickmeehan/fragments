# frozen_string_literal: true

require "yaml"

module Renders
  # The diagram in renders/README.md, drawn from what runs: the jobs and named steps of the CI workflow, and inside a
  # step that runs a script of ours, the stages that script announces (`stage "…"`). Rename a step or a stage and the
  # diagram follows; a test fails until the README has the new one.
  module Flow
    WORKFLOW = ".github/workflows/ci.yml"
    README = "renders/README.md"
    OPEN = "<!-- flow: `ruby renders/flow.rb --write` draws this from #{WORKFLOW} and bin/renders -->"
    CLOSE = "<!-- /flow -->"

    # A Mermaid flowchart of every job that has a named step.
    def self.mermaid(root)
      jobs = YAML.safe_load(File.read(File.join(root, WORKFLOW), encoding: "UTF-8")).fetch("jobs")
      jobs = jobs.select { |_, job| job.fetch("steps", []).any? { |step| step["name"] } }
      lines = ["flowchart TD"]
      jobs.each do |id, job|
        lines << "  subgraph #{id} [\"#{id} job\"]" << "    direction TB"
        steps = job.fetch("steps").select { |step| step["name"] }
        steps.each_with_index do |step, index|
          node = "#{id}_#{index}"
          stages = stages(root, step["run"])
          if stages.empty?
            lines << "    #{node}[\"#{label(step["name"])}\"]"
          else
            lines << "    subgraph #{node} [\"#{label(step["name"])}\"]" << "      direction TB"
            stages.each_with_index { |stage, at| lines << "      #{node}_#{at}[\"#{label(stage)}\"]" }
            lines << "      #{stages.each_index.map { |at| "#{node}_#{at}" }.join(" --> ")}" if stages.size > 1
            lines << "    end"
          end
        end
        lines << "    #{steps.each_index.map { |index| "#{id}_#{index}" }.join(" --> ")}" if steps.size > 1
        lines << "  end"
      end
      jobs.each do |id, job|
        Array(job["needs"]).each { |needed| lines << "  #{needed} --> #{id}" if jobs.key?(needed) }
      end
      lines.join("\n") + "\n"
    end

    # The stages of the script a step runs, when it runs one of ours.
    def self.stages(root, run)
      script = run.to_s[%r{\A\s*(bin/[\w-]+)}, 1]
      return [] unless script && File.file?(File.join(root, script))

      File.read(File.join(root, script), encoding: "UTF-8").scan(/^\s*stage "(.*)"$/).flatten
    end

    def self.label(text)
      text.gsub('"', "#quot;")
    end

    # The README with the diagram between its two markers replaced by today's.
    def self.readme(root)
      text = File.read(File.join(root, README), encoding: "UTF-8")
      before, rest = text.split(OPEN, 2)
      raise "#{README} has no #{OPEN}" unless rest

      before + OPEN + "\n```mermaid\n" + mermaid(root) + "```\n" + CLOSE + rest.split(CLOSE, 2).fetch(1)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  root = File.expand_path("..", __dir__)
  if ARGV == ["--write"]
    File.write(File.join(root, Renders::Flow::README), Renders::Flow.readme(root))
  else
    puts Renders::Flow.mermaid(root)
  end
end
