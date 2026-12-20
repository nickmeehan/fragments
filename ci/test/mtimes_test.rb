# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "tmpdir"
require_relative "../mtimes"

class MtimesTest < Minitest::Test
  Mtimes = CI::Mtimes

  def checkout(folder, files)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
      File.write(File.join(folder, path), content)
    end
    folder
  end

  def times(folder)
    Dir.glob("**/*", base: folder).sort.to_h { |path| [path, File.mtime(File.join(folder, path))] }
  end

  def test_two_checkouts_agree_on_what_is_the_same_and_only_on_that
    Dir.mktmpdir do |one|
      Dir.mktmpdir do |two|
        checkout(one, "Fragments/App.swift" => "app", "Fragments/Panel.swift" => "panel", "project.yml" => "name")
        checkout(two, "Fragments/App.swift" => "app", "Fragments/Panel.swift" => "panel, changed",
                      "project.yml" => "name")
        File.utime(Time.now - 3600, Time.now - 3600, File.join(two, "project.yml"))
        Mtimes.set(one)
        Mtimes.set(two)
        a = times(one)
        b = times(two)
        assert_equal a["Fragments/App.swift"], b["Fragments/App.swift"]
        assert_equal a["project.yml"], b["project.yml"]
        refute_equal a["Fragments/Panel.swift"], b["Fragments/Panel.swift"]
        assert_equal a["Fragments"], b["Fragments"], "the same names in a folder, the same time"
      end
    end
  end

  def test_a_folder_with_a_file_more_gets_another_time
    Dir.mktmpdir do |one|
      Dir.mktmpdir do |two|
        checkout(one, "Actions/Rex.swift" => "rex")
        checkout(two, "Actions/Rex.swift" => "rex", "Actions/Cowork.swift" => "cowork")
        Mtimes.set(one)
        Mtimes.set(two)
        refute_equal times(one)["Actions"], times(two)["Actions"]
        assert_equal times(one)["Actions/Rex.swift"], times(two)["Actions/Rex.swift"]
      end
    end
  end

  def test_leaves_what_git_and_the_builds_keep_alone
    Dir.mktmpdir do |folder|
      checkout(folder, "App.swift" => "app", "build/DerivedData/x.o" => "object", "tmp/log" => "log",
                       "FragmentsCore/.build/debug/y.o" => "object", ".git/HEAD" => "ref")
      kept = Time.at(1_700_000_000)
      %w[build/DerivedData/x.o tmp/log FragmentsCore/.build/debug/y.o .git/HEAD].each do |path|
        File.utime(kept, kept, File.join(folder, path))
      end
      assert_equal 3, Mtimes.set(folder), "the root, App.swift and FragmentsCore"
      %w[build/DerivedData/x.o tmp/log FragmentsCore/.build/debug/y.o .git/HEAD].each do |path|
        assert_equal kept, File.mtime(File.join(folder, path)), path
      end
    end
  end

  def test_times_are_in_the_past_and_whole_seconds
    stamp = Mtimes.time("anything")
    assert_operator stamp, :<, Time.utc(2010, 1, 1)
    assert_operator stamp, :>=, Time.utc(2001, 1, 1)
    assert_equal stamp.to_i, stamp.to_r
  end

  def test_leaves_links_alone
    Dir.mktmpdir do |folder|
      checkout(folder, "App.swift" => "app")
      File.symlink("App.swift", File.join(folder, "link"))
      assert_equal 2, Mtimes.set(folder)
    end
  end
end
