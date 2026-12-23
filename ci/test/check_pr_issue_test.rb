require "minitest/autorun"
require "open3"

class CheckPrIssueTest < Minitest::Test
  CHECK = File.expand_path("../../bin/check-pr-issue", __dir__)

  def test_a_description_that_says_where_it_comes_from_passes
    ["Why.\n\nCloses nickmeehan/fragments-home#33\n", "Closes #4\r\n\r\nWhy.", "Part of nickmeehan/ukkei#5.", "No issue"]
      .each { |body| assert passes?(body), body }
  end

  def test_a_description_github_would_close_nothing_for_fails
    ["", "Why.", "See #4", "Closes #1, #2", "`Closes #4`", "<!-- Closes #4 -->", "```\nCloses #4\n```"]
      .each { |body| refute passes?(body), body }
  end

  private

  def passes?(body) = Open3.capture2e(CHECK, "-", stdin_data: body).last.success?
end
