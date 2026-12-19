# frozen_string_literal: true

require "zlib"

module Renders
  # One picture the tour took, read from its PNG: the size and every pixel as four bytes (red, green, blue, alpha).
  # Reads what macOS writes for a window: 8 bits a channel, RGB or RGBA, not interlaced.
  class Picture
    class Unreadable < StandardError; end

    SIGNATURE = "\x89PNG\r\n\x1A\n".b

    # Where two pictures differ: how many pixels, and the box that holds them all (left, top, right, bottom, counted
    # from the top left, the last column and row included). `sizes` is set instead when the pictures' sizes differ.
    Difference = Struct.new(:pixels, :box, :sizes, keyword_init: true) do
      def to_s
        return "#{sizes[0].join("×")} became #{sizes[1].join("×")}" if sizes

        left, top, right, bottom = box
        "#{pixels} #{pixels == 1 ? "pixel differs" : "pixels differ"}, between #{left},#{top} and #{right},#{bottom}"
      end

      def to_h
        sizes ? { "sizes" => sizes } : { "pixels" => pixels, "box" => box }
      end
    end

    attr_reader :width, :height, :rows

    def self.read(path)
      data = File.binread(path)
      raise Unreadable, "#{path} is not a PNG" unless data.start_with?(SIGNATURE)

      header = nil
      packed = "".b
      at = SIGNATURE.bytesize
      while at + 8 <= data.bytesize
        length, kind = data.byteslice(at, 8).unpack("Na4")
        header = data.byteslice(at + 8, length).unpack("NNCCCCC") if kind == "IHDR"
        packed << data.byteslice(at + 8, length) if kind == "IDAT"
        at += length + 12
      end
      width, height, depth, color, _, _, interlace = header
      channels = { 2 => 3, 6 => 4 }[color]
      unless depth == 8 && channels && interlace.zero?
        raise Unreadable, "#{path}: only 8-bit RGB or RGBA PNGs without interlacing can be read"
      end

      rows = unfilter(Zlib::Inflate.inflate(packed), width * channels, channels)
      rows.map! { |row| row.each_slice(3).flat_map { |pixel| pixel << 255 } } if channels == 3
      new(width, height, rows.map { |row| row.pack("C*") })
    end

    # PNG stores each row as its difference from the pixels before it; this undoes that, row by row.
    def self.unfilter(raw, stride, step)
      above = Array.new(stride, 0)
      (0...raw.bytesize / (stride + 1)).map do |y|
        filter = raw.getbyte(y * (stride + 1))
        row = raw.byteslice(y * (stride + 1) + 1, stride).unpack("C*")
        case filter
        when 1 then (step...stride).each { |i| row[i] = (row[i] + row[i - step]) & 255 }
        when 2 then stride.times { |i| row[i] = (row[i] + above[i]) & 255 }
        when 3 then stride.times { |i| row[i] = (row[i] + (((i < step ? 0 : row[i - step]) + above[i]) >> 1)) & 255 }
        when 4
          stride.times do |i|
            before = i < step ? [0, 0] : [row[i - step], above[i - step]]
            row[i] = (row[i] + paeth(before[0], above[i], before[1])) & 255
          end
        end
        above = row
      end
    end

    def self.paeth(left, up, corner)
      toward_left = (up - corner).abs
      toward_up = (left - corner).abs
      toward_corner = (left + up - 2 * corner).abs
      if toward_left <= toward_up && toward_left <= toward_corner then left
      elsif toward_up <= toward_corner then up
      else corner
      end
    end

    def initialize(width, height, rows)
      @width = width
      @height = height
      @rows = rows
    end

    # nil when the two show the same screen: no channel of any pixel more than `tolerance` of 255 apart. An overlay
    # scroll bar fades on its own clock and can land a grey level apart between two renders of the same code; a real
    # change moves far more.
    def difference(from, tolerance: 2)
      unless width == from.width && height == from.height
        return Difference.new(sizes: [[from.width, from.height], [width, height]])
      end

      pixels = 0
      left = top = right = bottom = nil
      rows.each_with_index do |row, y|
        next if row == from.rows[y]

        mine = row.unpack("C*")
        theirs = from.rows[y].unpack("C*")
        width.times do |x|
          at = x * 4
          next if mine[at] == theirs[at] && mine[at + 1] == theirs[at + 1] && mine[at + 2] == theirs[at + 2] &&
                  mine[at + 3] == theirs[at + 3]
          next unless (0..3).any? { |channel| (mine[at + channel] - theirs[at + channel]).abs > tolerance }

          pixels += 1
          left = x if left.nil? || x < left
          right = x if right.nil? || x > right
          top ||= y
          bottom = y
        end
      end
      pixels.zero? ? nil : Difference.new(pixels: pixels, box: [left, top, right, bottom])
    end
  end
end
