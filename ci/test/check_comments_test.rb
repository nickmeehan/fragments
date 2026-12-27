# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"

class CheckCommentsTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def test_a_failed_search_is_not_a_clean_one
    Dir.mktmpdir do |not_a_checkout|
      FileUtils.mkdir_p("#{not_a_checkout}/bin")
      FileUtils.cp(File.join(ROOT, "bin/check-comments"), "#{not_a_checkout}/bin/")
      out, status = Open3.capture2e("#{not_a_checkout}/bin/check-comments")
      refute status.success?
      assert_includes out, "git grep failed"
    end
  end

  def lines_flagged(path, text)
    Dir.mktmpdir do |checkout|
      FileUtils.mkdir_p(["#{checkout}/bin", File.dirname("#{checkout}/#{path}")])
      FileUtils.cp(File.join(ROOT, "bin/check-comments"), "#{checkout}/bin/")
      File.write("#{checkout}/#{path}", text)
      system("git", "init", "-q", checkout, exception: true)
      out, status = Open3.capture2e("#{checkout}/bin/check-comments")
      flagged = out.scan(/^#{Regexp.escape(path)}:(\d+):/).flatten.map(&:to_i)
      assert_equal flagged.empty?, status.success?, out
      flagged
    end
  end

  def test_a_comment_is_flagged_in_every_language_here
    {
      "A.swift" => ["let a = 1 //\twhy\n", "/// why\n", "let a = 1 /* why */\n"],
      "a.rb" => ["a = 1 #\twhy\n", "#a = 1\n", "a = 1 #\x20so it runs #\x20rubocop:disable Lint/A\n"],
      "a.sh" => ["exit 1 ##\twhy\n"], "a.yml" => ["  #a: 1\n"], "a.js" => ["f();/* why */\n", "f(//\twhy\n"],
      "a.css" => ["a {} /* why */\n"], "a.svg" => ["<svg><!-- why --></svg>\n"],
      "a.html" => ["<p></p><!-- why -->\n", "<style>a {} /* why */</style>\n"]
    }.each { |path, texts| texts.each { |text| assert_equal [1], lines_flagged(path, text), "#{path}: #{text}" } }
  end

  def test_code_that_only_looks_like_a_comment_is_not
    {
      "A.swift" => "#if DEBUG\nlet a = \"https://x */*\"\n#endif\n", "a.rb" => "#!/usr/bin/env ruby\nputs \"a#b \#{c}\"\n\#{d}\n",
      "a.sh" => "# shellcheck disable=SC2086\necho $# ${a#b}\n", "a.md" => "# A heading\n"
    }.each { |path, text| assert_empty lines_flagged(path, text), path }
  end

  def test_only_the_public_interface_keeps_its_documentation
    assert_empty lines_flagged("FragmentsCore/Sources/FragmentsAction/A.swift", "/// Why.\npublic let a = 1\n")
    assert_equal [1], lines_flagged("FragmentsCore/Sources/FragmentsAction/A.swift", "//\twhy\npublic let a = 1\n")
  end
end
