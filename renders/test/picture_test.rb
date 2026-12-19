# frozen_string_literal: true

require_relative "helper"
require_relative "../picture"

class PictureTest < Minitest::Test
  include RendersHelper

  def test_reads_size_and_pixels
    in_folder do |folder|
      png("#{folder}/a.png", dots: { [1, 2] => [1, 2, 3, 4] })
      picture = Renders::Picture.read("#{folder}/a.png")
      assert_equal [4, 3], [picture.width, picture.height]
      assert_equal [1, 2, 3, 4], picture.rows[2].byteslice(4, 4).bytes
      assert_equal [10, 20, 30, 255], picture.rows[0].byteslice(0, 4).bytes
    end
  end

  def test_a_grey_level_or_two_is_the_same_picture
    in_folder do |folder|
      png("#{folder}/a.png")
      png("#{folder}/b.png", dots: { [0, 0] => [12, 18, 30, 255] })
      assert_nil Renders::Picture.read("#{folder}/a.png").difference(Renders::Picture.read("#{folder}/b.png"))
    end
  end

  def test_says_how_many_pixels_differ_and_where
    in_folder do |folder|
      png("#{folder}/a.png")
      png("#{folder}/b.png", dots: { [1, 0] => [13, 20, 30, 255], [3, 2] => [10, 20, 30, 0] })
      difference = Renders::Picture.read("#{folder}/a.png").difference(Renders::Picture.read("#{folder}/b.png"))
      assert_equal 2, difference.pixels
      assert_equal [1, 0, 3, 2], difference.box
      assert_equal "2 pixels differ, between 1,0 and 3,2", difference.to_s
    end
  end

  def test_another_size_is_a_difference
    in_folder do |folder|
      png("#{folder}/a.png")
      png("#{folder}/b.png", height: 5)
      difference = Renders::Picture.read("#{folder}/a.png").difference(Renders::Picture.read("#{folder}/b.png"))
      assert_equal "4×5 became 4×3", difference.to_s
    end
  end

  def test_refuses_what_is_not_a_png
    in_folder do |folder|
      File.write("#{folder}/a.png", "not a picture")
      assert_raises(Renders::Picture::Unreadable) { Renders::Picture.read("#{folder}/a.png") }
    end
  end
end
