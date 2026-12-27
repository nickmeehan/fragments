# frozen_string_literal: true

require "cgi"
require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"

class SiteTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  WINDOWS = [[320, 568], [375, 667], [390, 844], [768, 600], [1024, 500], [1280, 640], [1440, 900], [1920, 1080]].freeze
  CHROMES = ["google-chrome", "google-chrome-stable", "chromium",
             "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"].freeze

  LINKS_THAT_COVER_EACH_OTHER = <<~JS
    addEventListener("load", async () => {
      const covering = []
      for (const frame of document.querySelectorAll("iframe")) {
        const page = frame.contentDocument
        await page.fonts.ready
        const links = [...page.querySelectorAll("a, button")].filter((link) => link.getClientRects().length)
        const lines = links.map((link) => [...link.getClientRects()])
        const cover = (a, b) => Math.min(a.right, b.right) - Math.max(a.left, b.left) > 1 &&
          Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 1
        covering.push({ at: frame.title, links: links.length })
        links.forEach((one, i) => links.slice(i + 1).forEach((other, j) => {
          if (lines[i].some((a) => lines[i + 1 + j].some((b) => cover(a, b)))) covering.push({ at: frame.title, over: [one.textContent.trim(), other.textContent.trim()] })
        }))
      }
      document.body.innerHTML = ""
      document.body.append(Object.assign(document.createElement("pre"), { textContent: JSON.stringify(covering) }))
    })
  JS

  def chrome
    CHROMES.find { |name| name.start_with?("/") ? File.exist?(name) : system("command -v #{name} > /dev/null") }
  end

  def looked_at_in_every_window(site)
    pages = Dir["#{site}/**/index.html"].sort
    frames = pages.product(WINDOWS).map do |page, (width, height)|
      %(<iframe title="#{page.delete_prefix("#{site}/")} at #{width}×#{height}" src="file://#{page}" width="#{width}" height="#{height}"></iframe>)
    end
    Dir.mktmpdir do |folder|
      File.write("#{folder}/frames.html", "<!doctype html><meta charset=utf-8><body>#{frames.join}<script>#{LINKS_THAT_COVER_EACH_OTHER}</script>")
      out, err, = Open3.capture3(chrome, "--headless", "--no-sandbox", "--disable-gpu", "--disable-web-security",
                                 "--allow-file-access-from-files", "--user-data-dir=#{folder}/profile",
                                 "--host-resolver-rules=MAP * ~NOTFOUND", "--virtual-time-budget=5000", "--dump-dom",
                                 "file://#{folder}/frames.html")
      found = out.dup.force_encoding("UTF-8")[%r{<pre>(.*?)</pre>}m, 1]
      flunk "Chrome never looked at the pages: #{err.lines.last(5).join}" unless found
      return JSON.parse(CGI.unescapeHTML(found)).partition { |entry| entry["links"] }
    end
  end

  def assert_no_link_covers_another(site)
    looked, covering = looked_at_in_every_window(site)
    assert_equal Dir["#{site}/**/index.html"].size * WINDOWS.size, looked.size
    assert(looked.all? { |entry| entry["links"].positive? }, "a page without a link wasn't laid out")
    assert_empty covering.map { |entry| "#{entry["at"]}: “#{entry["over"].join("” and “")}”" }, "a click there opens the wrong one"
  end

  def test_no_link_lies_over_another_at_any_window_size
    unless chrome
      refute ENV.key?("GITHUB_ACTIONS"), "GitHub's Ubuntu has Chrome: say where it went in CHROMES"
      skip "no Chrome here to lay the site out with: CI has one"
    end
    assert_no_link_covers_another(File.join(ROOT, "site"))
  end
end
