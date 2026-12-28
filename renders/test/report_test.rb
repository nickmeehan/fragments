# frozen_string_literal: true

require_relative "helper"
require_relative "../report"

class ReportTest < Minitest::Test
  include RendersHelper

  VIEW = <<~SWIFT
    struct Panel: View {
        var body: some View {
            Text(model.isEmpty ? "None" : "Some")
        }
    }
  SWIFT

  def renders(root, pictures:, drawn: ["\"None\"", "\"Some\""])
    FileUtils.mkdir_p("#{root}/Fragments")
    File.write("#{root}/Fragments/Panel.swift", VIEW)
    folder = "#{root}/tmp/renders"
    FileUtils.mkdir_p("#{folder}/coverage")
    span = lambda do |line, text, count|
      at = VIEW.lines[line - 1].index(text) + 1
      [line, at, line, at + text.size, count, 0, 0, 0]
    end
    pictures.each_with_index do |name, index|
      sides = ["\"None\"", "\"Some\""].map { |text| span.call(3, text, drawn.include?(text) ? index : 0) }
      function = {
        "name" => "App.Panel.body.getter : some", "filenames" => ["#{root}/Fragments/Panel.swift"],
        "regions" => [[2, 25, 4, 6, index, 0, 0, 0]] + sides
      }
      export = format("%s/coverage/%03d-%s.json", folder, index, name)
      File.write(export, JSON.generate("data" => [{ "functions" => [function] }]))
    end
    folder
  end

  def test_a_picture_with_nothing_drawn_in_it_fails_the_run
    in_folder do |root|
      folder = renders(root, pictures: ["launch", "panel", "panel-empty"])
      png("#{folder}/head/panel.png", color: [0, 0, 0, 0])
      png("#{folder}/head/panel-empty.png", color: [0, 0, 0, 0], dots: { [3, 2] => [0, 0, 0, 1] })
      report = Renders::Report.new(folder, root: root)
      refute report.complete?
      assert_equal "Nothing is drawn in panel: it was imaged before the window drew.", report.error
    end
  end

  def test_a_complete_run_names_every_screen_under_its_answer
    in_folder do |root|
      folder = renders(root, pictures: ["launch", "panel", "panel-empty"])
      png("#{folder}/head/panel.png")
      png("#{folder}/base/panel.png")
      png("#{folder}/head/panel-empty.png")
      png("#{folder}/base/old.png")
      report = Renders::Report.new(folder, root: root, against: "origin/main")
      report.write

      assert report.complete?
      assert_equal <<~MARKDOWN, File.read("#{folder}/summary.md")
        **Renders against `origin/main`**: 0 changed · 1 net new · 1 removed · 1 no change

        - Changed: none
        - Net new: `panel-empty`
        - Removed: `old`
        - No change: `panel`

        Look at every changed, new and removed one: a change nobody meant is a regression.
      MARKDOWN
      json = JSON.parse(File.read("#{folder}/renders.json"))
      assert_equal true, json["complete"]
      assert_equal(
        [["panel", "no change", "head/panel.png", "base/panel.png"],
         ["panel-empty", "net new", "head/panel-empty.png", nil], ["old", "removed", nil, "base/old.png"]],
        json["screens"].map { |screen| screen.values_at("name", "answer", "head", "base") })
      assert_equal ["panel", "panel-empty"], json["variants"].first["drawn_by"]
      assert_includes File.read("#{folder}/variants.md"), "## Panel"

      page = File.read("#{folder}/report/report.md")
      assert_includes page, "## Net new (1)\n\n### `panel-empty`\n\n![panel-empty](panel-empty.png)\n"
      assert_includes page, "## Removed (1)\n\n### `old`\n\n![old, as it was](old.before.png)\n"
      assert_includes page, "## Changed (0)\n\nNone.\n"
      assert_equal(
        ["old.before.png", "panel-empty.png", "panel.png", "report.md"], Dir.children("#{folder}/report").sort)
    end
  end

  def test_a_changed_screen_shows_before_and_after
    in_folder do |root|
      folder = renders(root, pictures: ["launch", "panel"])
      png("#{folder}/head/panel.png", dots: { [0, 0] => [255, 255, 255, 255] })
      png("#{folder}/base/panel.png")
      report = Renders::Report.new(folder, root: root, against: "origin/main")
      report.write
      page = File.read("#{folder}/report/report.md")
      assert_includes page, "### `panel`\n\n1 pixel differs, between 0,0 and 0,0.\n\n| Before | After |\n" \
                            "| --- | --- |\n| ![panel, before](panel.before.png) | ![panel, after](panel.png) |\n"
      refute FileUtils.identical?("#{folder}/report/panel.before.png", "#{folder}/report/panel.png")
    end
  end

  def test_a_gap_still_reports_and_says_no_change_is_incomplete
    in_folder do |root|
      folder = renders(root, pictures: ["launch", "panel"], drawn: ["\"Some\""])
      png("#{folder}/head/panel.png")
      png("#{folder}/base/panel.png")
      report = Renders::Report.new(folder, root: root, against: "origin/main")
      report.write

      refute report.complete?
      assert_equal ["Fragments/Panel.swift:3: `\"None\"` never ran"], report.complaints
      assert_equal(
        "::error file=Fragments/Panel.swift,line=3,title=No picture draws this::never ran. Add a step to the tour " \
        "in Fragments/Snapshot.swift that reaches it, and a picture of it.",
        report.complaints(annotations: true).last)
      summary = File.read("#{folder}/summary.md")
      assert_includes summary, "- No change: `panel`\n"
      assert_includes summary, "> **“No change” is incomplete.**\n> 1 branch of view code ran in no picture, " \
                               "so no picture here shows it:\n>\n> - `Fragments/Panel.swift:3` `\"None\"`: never ran\n"
      assert_includes File.read("#{folder}/report/report.md"), "> **“No change” is incomplete.**"
      json = JSON.parse(File.read("#{folder}/renders.json"))
      assert_equal false, json["complete"]
      assert_equal(
        [["Fragments/Panel.swift", 3, "\"None\"", "never ran"]],
        json["gaps"].map { |gap| gap.values_at("file", "line", "code", "why") })
    end
  end

  def test_a_tour_that_stopped_is_incomplete_too
    in_folder do |root|
      folder = renders(root, pictures: ["launch", "panel"])
      png("#{folder}/head/panel.png")
      File.write("#{folder}/head/error.txt", "snapshot failed: the menu bar item's menu didn't open\n")
      report = Renders::Report.new(folder, root: root)
      report.write
      refute report.complete?
      summary = File.read("#{folder}/summary.md")
      assert_equal "**Renders**: 1 screen, nothing to compare it with", summary.lines.first.chomp
      assert_includes summary, "The tour stopped early, so screens after that point have no picture: snapshot failed"
      refute File.exist?("#{folder}/report"), "nothing to publish without a base"
    end
  end

  def test_a_base_tour_that_stopped_is_said_too
    in_folder do |root|
      folder = renders(root, pictures: ["launch", "panel"])
      png("#{folder}/head/panel.png")
      FileUtils.mkdir_p("#{folder}/base")
      File.write("#{folder}/base/error.txt", "snapshot failed: no update to draw\n")
      report = Renders::Report.new(folder, root: root, against: "origin/main")

      refute report.complete?
      assert_equal(
        ["The base's tour stopped early, so screens after that point only look new: " \
         "snapshot failed: no update to draw"],
        report.complaints)
      assert_includes report.summary, "- Net new: `panel`\n"
    end
  end

  def test_counters_from_another_checkout_are_an_error_not_a_pass
    in_folder do |root|
      folder = renders(root, pictures: ["launch", "panel"])

      report = Renders::Report.new(folder, root: "#{root}/elsewhere")

      refute report.complete?
      assert_equal ["The counters name no view code under #{root}/elsewhere."], report.complaints
    end
  end

  def test_past_fifty_pictures_the_report_names_the_file_instead
    in_folder do |root|
      names = (1..52).map { |number| format("screen-%02d", number) }
      folder = renders(root, pictures: ["launch"] + names)
      names.each { |name| png("#{folder}/head/#{name}.png", width: 1, height: 1) }
      png("#{folder}/base/screen-52.png", width: 1, height: 1, color: [0, 0, 0, 255])
      FileUtils.mkdir_p("#{folder}/base")
      Renders::Report.new(folder, root: root, against: "origin/main").write
      attached = Dir.children("#{folder}/report").grep(/\.png\z/)
      assert_equal 50, attached.size
      assert_includes attached, "screen-52.before.png", "the changed screen comes first"
      assert_includes File.read("#{folder}/report/report.md"),
                      "No room for the picture here: `head/screen-51.png` in the `renders` workflow artifact."
    end
  end
end
