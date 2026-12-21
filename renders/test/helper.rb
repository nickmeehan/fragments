# frozen_string_literal: true

require "fileutils"
require "json"
require "minitest/autorun"
require "tmpdir"
require "zlib"

Encoding.default_external = Encoding::UTF_8

module RendersHelper
  def png(path, width: 4, height: 3, color: [10, 20, 30, 255], dots: {})
    rows = Array.new(height) { |y| Array.new(width) { |x| dots.fetch([x, y], color) } }
    raw = rows.map { |row| "\x00".b + row.flatten.pack("C*") }.join
    chunk = lambda do |kind, data|
      [data.bytesize].pack("N") + kind + data + [Zlib.crc32(kind + data)].pack("N")
    end
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(
      path,
      "\x89PNG\r\n\x1A\n".b + chunk.call("IHDR", [width, height, 8, 6, 0, 0, 0].pack("NNCCCCC")) +
        chunk.call("IDAT", Zlib::Deflate.deflate(raw)) + chunk.call("IEND", "".b))
  end

  def in_folder
    Dir.mktmpdir("renders") { |folder| yield folder }
  end
end
