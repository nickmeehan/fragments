# frozen_string_literal: true

require_relative "helper"
require_relative "../screens"

class ScreensTest < Minitest::Test
  include RendersHelper

  def test_every_capture_gets_exactly_one_answer
    in_folder do |folder|
      png("#{folder}/head/same.png")
      png("#{folder}/base/same.png")
      png("#{folder}/head/moved.png", dots: { [2, 1] => [200, 0, 0, 255] })
      png("#{folder}/base/moved.png")
      png("#{folder}/head/fresh.png")
      png("#{folder}/base/gone.png")
      screens = Renders::Screens.sort(folder, order: ["same", "moved", "fresh"])
      assert_equal(
        { "same" => "no change", "moved" => "changed", "fresh" => "net new", "gone" => "removed" },
        screens.map { |screen| [screen.name, screen.answer] }.to_h)
      moved, gone = screens.values_at(1, 3)
      assert_equal "1 pixel differs, between 2,1 and 2,1", moved.difference.to_s
      assert_equal ["head/moved.png", "base/moved.png"], [moved.head, moved.base]
      assert_equal [nil, "base/gone.png"], [gone.head, gone.base]
    end
  end

  def test_without_a_base_there_is_no_answer
    in_folder do |folder|
      png("#{folder}/head/b.png")
      png("#{folder}/head/a.png")
      screens = Renders::Screens.sort(folder)
      assert_equal [["a", nil], ["b", nil]], screens.map { |screen| [screen.name, screen.answer] }
    end
  end
end
