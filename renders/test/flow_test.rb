# frozen_string_literal: true

require_relative "helper"
require_relative "../flow"

class FlowTest < Minitest::Test
  include RendersHelper

  WORKFLOW = <<~YAML
    jobs:
      lint:
        steps:
          - run: bin/lint
      draw:
        steps:
          - uses: actions/checkout@v4
          - name: Draw the "screens"
            run: bin/draw --against main
          - name: Keep them
            uses: actions/upload-artifact@v4
      publish:
        needs: draw
        steps:
          - name: Publish
            run: gh publish
  YAML

  def test_draws_named_steps_and_the_stages_of_a_script
    in_folder do |root|
      FileUtils.mkdir_p([File.join(root, ".github/workflows"), File.join(root, "bin")])
      File.write(File.join(root, Renders::Flow::WORKFLOW), WORKFLOW)
      File.write(File.join(root, "bin/draw"), "stage() { echo \"$1\"; }\nstage \"Build\"\nmake\n  stage \"Tour\"\n")

      assert_equal <<~MERMAID, Renders::Flow.mermaid(root)
        flowchart TD
          subgraph draw ["draw job"]
            direction TB
            subgraph draw_0 ["Draw the #quot;screens#quot;"]
              direction TB
              draw_0_0["Build"]
              draw_0_1["Tour"]
              draw_0_0 --> draw_0_1
            end
            draw_1["Keep them"]
            draw_0 --> draw_1
          end
          subgraph publish ["publish job"]
            direction TB
            publish_0["Publish"]
          end
          draw --> publish
      MERMAID
    end
  end

  def test_the_readme_has_todays_diagram
    root = File.expand_path("../..", __dir__)

    assert_equal Renders::Flow.readme(root), File.read(File.join(root, Renders::Flow::README), encoding: "UTF-8"),
                 "renders/README.md is behind the workflow or bin/renders: run `ruby renders/flow.rb --write`"
  end
end
