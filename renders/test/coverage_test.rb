# frozen_string_literal: true

require_relative "helper"
require_relative "../coverage"
require_relative "../variants"

class CoverageTest < Minitest::Test
  include RendersHelper

  SOURCE = <<~SWIFT
    struct ListView: View {
        var body: some View {
            if model.isEmpty {
                Text("None")
            } else {
                Text(pinned ? "⌘1" : "plain")
            }
            Button("Go") { go() }
        }

        private var footer: [String] {
            if model.isTitling { return ["save"] }
            return ["open"]
        }
    }

    struct Scenes: App {
        var body: some Scene {
            Settings { ListView() }
        }
    }
  SWIFT

  def byte_column(line, text, edge = :start)
    row = SOURCE.lines.fetch(line - 1)
    row[0, row.index(text)].bytesize + (edge == :end ? text.bytesize : 0) + 1
  end

  def region(count, from, to)
    [*from, *to, count, 0, 0, 0]
  end

  def within(count, line, text)
    region(count, [line, byte_column(line, text)], [line, byte_column(line, text, :end)])
  end

  def export(folder, name, counts)
    count = ->(key) { counts.fetch(key, 0) }
    after_the_if_counted_twice = region(count.call(:rows) * 2, [7, byte_column(7, "}", :end)], [9, byte_column(9, "}")])
    body = [
      region(count.call(:body), [2, byte_column(2, "{")], [9, byte_column(9, "}", :end)]),
      within(count.call(:body), 3, "model.isEmpty"),
      region(count.call(:empty), [3, byte_column(3, "{")], [5, byte_column(5, "}", :end)]),
      region(count.call(:rows), [5, byte_column(5, "{")], [7, byte_column(7, "}", :end)]),
      after_the_if_counted_twice,
      within(count.call(:pinned), 6, "\"⌘1\""),
      within(count.call(:plain), 6, "\"plain\""),
    ]
    footer = [
      region(count.call(:footer), [11, byte_column(11, "{")], [14, byte_column(14, "}", :end)]),
      within(count.call(:footer), 12, "model.isTitling"),
      within(count.call(:titling), 12, "{ return [\"save\"] }"),
      region(count.call(:open), [12, byte_column(12, "}", :end)], [14, byte_column(14, "}")]),
    ]
    functions = [
      { "name" => "App.ListView.body.getter : some", "regions" => body },
      { "name" => "closure #1 () -> () in App.ListView.body.getter : some",
        "regions" => [within(count.call(:tap), 8, "{ go() }")] },
      { "name" => "App.ListView.footer.getter : [Swift.String]", "regions" => footer },
      { "name" => "App.Scenes.body.getter : some",
        "regions" => [region(count.call(:scenes), [18, byte_column(18, "{")], [20, byte_column(20, "}", :end)])] },
      { "name" => "closure #1 () -> App.ListView in App.Scenes.body.getter : some",
        "regions" => [within(count.call(:settings), 19, "{ ListView() }")] },
    ]
    functions.each { |function| function["filenames"] = ["/build/Fragments/Views.swift"] }
    path = File.join(folder, "#{name}.json")
    File.write(path, JSON.generate("data" => [{ "functions" => functions }]))
    [name.sub(/\A\d+-/, ""), path]
  end

  def coverage(folder, exports, pictures)
    FileUtils.mkdir_p("#{folder}/Fragments")
    File.write("#{folder}/Fragments/Views.swift", SOURCE)
    File.write("#{folder}/Fragments/Model.swift", "struct Model {}\n")
    views = Renders::Coverage.view_files(folder)
    Renders::Coverage.new(exports, pictures: pictures, root: "/build", views: views, sources: folder)
  end

  def codes(regions)
    regions.map(&:code)
  end

  def test_view_files_are_the_ones_with_a_body
    in_folder do |folder|
      coverage(folder, [], [])
      assert_equal ["Fragments/Views.swift"], Renders::Coverage.view_files(folder)
    end
  end

  def test_a_region_is_drawn_by_the_pictures_it_ran_for
    in_folder do |folder|
      launch = { scenes: 1, settings: 1 }
      list = launch.merge(body: 1, rows: 1, plain: 1, footer: 1, open: 1)
      pinned = list.merge(body: 2, rows: 2, pinned: 1, footer: 2, open: 2)
      coverage = coverage(
        folder,
        [export(folder, "000-launch", launch), export(folder, "001-list", list), export(folder, "002-pinned", pinned)],
        ["list", "pinned"])
      assert_equal ["list", "pinned"], coverage.captures
      drawn = coverage.regions.map { |region| [region.code, region.drawn_by] }.to_h
      assert_equal ["list", "pinned"], drawn["var body: some View {"]
      assert_equal ["pinned"], drawn["\"⌘1\""]
      assert_equal ["list"], drawn["\"plain\""]
      assert_equal ["if model.isEmpty {", "if model.isTitling { return [\"save\"] }"], codes(coverage.gaps)
      assert_equal ["never ran", "never ran"], coverage.gaps.map(&:why)
      assert_equal "Fragments/Views.swift:3", coverage.gaps.first.to_s
    end
  end

  def test_a_branch_inside_an_undrawn_branch_is_the_same_gap
    in_folder do |folder|
      launch = { scenes: 1, settings: 1 }
      list = launch.merge(body: 1, empty: 1, footer: 1, open: 1)
      coverage = coverage(folder, [export(folder, "000-launch", launch), export(folder, "001-list", list)], ["list"])
      assert_equal ["} else {", "if model.isTitling { return [\"save\"] }"], codes(coverage.gaps)
    end
  end

  def test_handlers_conditions_and_the_code_after_a_block_that_stays_are_no_variants
    in_folder do |folder|
      launch = { scenes: 1, settings: 1 }
      all = launch.merge(body: 1, empty: 1, rows: 1, pinned: 1, plain: 1, tap: 0, footer: 1, titling: 1, open: 1)
      coverage = coverage(folder, [export(folder, "000-launch", launch), export(folder, "001-list", all)], ["list"])
      assert_empty coverage.gaps, "the button's closure never ran, and it draws nothing"
      refute_includes codes(coverage.regions), "model.isEmpty"
      refute(coverage.regions.any? { |region| region.line == 7 }, "the code after the `if` in the view builder")
      assert_includes codes(coverage.regions), "return [\"open\"]", "after a block that returns: the other branch"
    end
  end

  def test_what_only_ran_at_launch_counts_for_a_scene_and_not_for_a_branch
    in_folder do |folder|
      launch = { scenes: 1, settings: 1, body: 1, empty: 1, footer: 1, titling: 1 }
      list = launch.merge(body: 2, rows: 1, pinned: 1, plain: 1, footer: 2, open: 1)
      coverage = coverage(folder, [export(folder, "000-launch", launch), export(folder, "001-list", list)], ["list"])
      scene = coverage.regions.find { |region| region.code == "var body: some Scene {" }
      assert scene.at_launch?
      assert scene.drawn?
      assert_equal ["if model.isEmpty {", "if model.isTitling { return [\"save\"] }"], codes(coverage.gaps)
      assert_equal "ran only as the app launched, before any picture", coverage.gaps.first.why
    end
  end

  def test_what_ran_on_the_way_between_pictures_counts_for_none
    in_folder do |folder|
      list = { scenes: 1, settings: 1, body: 1, rows: 1, plain: 1, footer: 1, open: 1 }
      passing = list.merge(body: 2, empty: 1, footer: 2, open: 2)
      titling = passing.merge(footer: 3, titling: 1)
      coverage = coverage(
        folder,
        [export(folder, "000-launch", { scenes: 1, settings: 1 }), export(folder, "001-list", list),
         export(folder, "002-settled", passing), export(folder, "003-titling", titling)],
        ["list", "titling"])
      assert_equal ["if model.isEmpty {", "\"⌘1\""], codes(coverage.gaps)
      assert_equal "ran only on the way between two pictures: no picture's last step drew it", coverage.gaps.first.why
      assert_equal ["list"], coverage.regions.find { |region| region.code == "var body: some View {" }.drawn_by
    end
  end

  def test_the_map_lists_each_view_with_its_branches_and_their_pictures
    in_folder do |folder|
      launch = { scenes: 1, settings: 1 }
      list = launch.merge(body: 1, rows: 1, plain: 1, footer: 1, open: 1)
      coverage = coverage(folder, [export(folder, "000-launch", launch), export(folder, "001-list", list)], ["list"])
      map = Renders::Variants.markdown(coverage)
      assert_includes map, "## ListView\n\n`Fragments/Views.swift`\n\n- 2: `var body: some View {` — `list`\n"
      assert_includes map, "  - 3: `if model.isEmpty {` — **never drawn**\n"
      assert_includes map, "    - 6: `\"plain\"` — `list`\n"
      assert_includes map, "## Scenes\n\n`Fragments/Views.swift`\n\n"
      assert_includes map, "- 18: `var body: some Scene {` — as the app launches\n"
      refute_includes map, "Settings {", "a closure that was drawn is structure, not a variant"
      assert_includes map, "3 gaps: marked **never drawn**."
    end
  end
end
