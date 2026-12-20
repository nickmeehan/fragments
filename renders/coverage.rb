# frozen_string_literal: true

require "json"

module Renders
  # What the tour drew, from the compiler's own counters. The renders build counts every region of code that runs: a
  # function's body, each branch of an `if` or a `switch`, each side of a `?:`, the right of a `??`, each closure.
  # The tour saves the counters at every picture, so a region whose count rose since the copy before it ran to draw
  # that picture. A copy with no picture is a checkpoint: what ran up to it counts for no picture (the app launching,
  # a state the tour only passes through). A region of view code that no picture drew is a gap: a screen or a variant
  # nobody compares.
  class Coverage
    # A region of view code and the captures that drew it. `code` is what the map shows for it; `owner` is the type it
    # is declared in. `launched` says it ran as the app launched, before the first picture; `passed`, that it ran on
    # the way between two pictures; `entry`, that it is the whole body of a function rather than a branch inside one.
    Region = Struct.new(
      :file, :line, :column, :end_line, :end_column, :owner, :code, :drawn_by, :launched, :passed, :entry,
      keyword_init: true
    ) do
      def to_s
        "#{file}:#{line}"
      end

      def holds?(other)
        file == other.file && ([line, column] <=> [other.line, other.column]) <= 0 &&
          ([end_line, end_column] <=> [other.end_line, other.end_column]) >= 0
      end

      # SwiftUI builds the app's scenes once, as it launches, and never again: their bodies can't run during a
      # picture, so having run at launch is all there is to ask of them. A branch is different. One that ran only
      # at launch was never drawn into a picture, and the tour has to reach it again.
      def at_launch?
        drawn_by.empty? && launched && entry
      end

      def drawn?
        !drawn_by.empty? || at_launch?
      end

      # What to say of a region no picture drew.
      def why
        return "ran only as the app launched, before any picture" if launched
        return "ran only on the way between two pictures: no picture's last step drew it" if passed

        "never ran"
      end

      def to_h
        {
          "file" => file, "line" => line, "column" => column, "owner" => owner, "code" => code,
          "drawn_by" => drawn_by, "at_launch" => at_launch?
        }
      end
    end

    # View code is every file with a SwiftUI body in it: what it holds decides what a screen shows.
    VIEW = /^\s*var body: some /.freeze
    TYPE = /^(?:(?:private|fileprivate|public|final|@\w+)\s+)*(?:struct|class|enum|actor|extension)\s+([\w.]+)/.freeze
    LEAVES = /\b(?:return|throw|break|continue)\b/.freeze
    CONDITION = /\b(?:if|guard|while|switch)\s*\z/.freeze

    def self.view_files(root, under: "Fragments")
      Dir.glob(File.join(under, "**", "*.swift"), base: root).sort.select do |file|
        File.read(File.join(root, file), encoding: "UTF-8").match?(VIEW)
      end
    end

    # Code that returns nothing draws nothing: it is a handler, run by a key or a click or as a view appears, and the
    # UI tests are what press those. Swift names a closure by its signature and the function around it, so one
    # `-> ()` anywhere in that chain marks the region as a handler's.
    def self.handler?(function)
      function.match?(/\)(?: async)?(?: throws)? -> \(\)(?: in |\z)/)
    end

    attr_reader :captures, :regions

    # `exports` are llvm-cov's JSON for each copy of the counters, in the tour's order: [name, path] pairs. `pictures`
    # names the copies that go with a picture; the rest are checkpoints. `root` is the checkout the paths in the
    # exports start with; `sources` is where to read the code from, when that is somewhere else (tests).
    def initialize(exports, pictures:, root:, views:, sources: root)
      @captures = exports.map(&:first) & pictures
      @sources = sources
      @lines = {}
      launched = {}
      passed = {}
      before = {}
      drawn = Hash.new { |hash, key| hash[key] = [] }
      entries = {}
      exports.each_with_index do |(name, path), index|
        counts = counts(JSON.parse(File.read(path, encoding: "UTF-8")), root, views, entries)
        counts.each do |key, count|
          next unless count > before.fetch(key, 0)

          if pictures.include?(name) then drawn[key] << name
          elsif index.zero? then launched[key] = true
          else passed[key] = true
          end
        end
        before = counts
      end
      # In the file's order, a region before the ones inside it.
      keys = entries.keys.sort_by { |file, line, column, last, last_column| [file, line, column, -last, -last_column] }
      @regions = (keys - idle(keys)).map do |key|
        file, line, column, end_line, end_column = key
        Region.new(
          file: file, line: line, column: column, end_line: end_line, end_column: end_column,
          owner: owner(file, line), code: code(key), drawn_by: drawn[key], launched: launched.fetch(key, false),
          passed: passed.fetch(key, false), entry: entries[key])
      end
    end

    # The regions no picture drew, outermost only: a branch inside an undrawn branch is the same gap.
    def gaps
      undrawn = regions.reject(&:drawn?)
      undrawn.reject { |region| undrawn.any? { |other| !other.equal?(region) && other.holds?(region) } }
    end

    # The region right around this one, if any: what the map nests it under.
    def parent(region)
      regions.select { |other| !other.equal?(region) && other.holds?(region) }.last
    end

    private

    # { [file, line, column, end line, end column] => count } for the view code in one export. Two functions can
    # share a region (a property wrapper's initializer has two); their counts add up.
    def counts(export, root, views, entries)
      counts = Hash.new(0)
      export.fetch("data").flat_map { |data| data.fetch("functions") }.each do |function|
        next if self.class.handler?(function.fetch("name"))

        function.fetch("regions").each_with_index do |(line, column, end_line, end_column, count, file, _, kind), index|
          next unless kind.zero? # code; the other kinds mark gaps between statements and macro expansions

          path = function.fetch("filenames").fetch(file).delete_prefix("#{root}/")
          next unless views.include?(path)

          key = [path, line, column, end_line, end_column]
          entries[key] ||= index.zero?
          counts[key] += count
        end
      end
      counts
    end

    # The regions that say nothing a region around them doesn't: they run whenever it does, so they are no variant.
    # The condition of an `if` or the subject of a `switch`. A region with no code in it, which is what follows the
    # last brace of a `switch`. And the code after an `if`, which the compiler counts apart for the case where the
    # `if` returned early: when the block can't leave (in a view builder none can), it always runs, and in a view
    # builder its count is wrong besides, twice the block's. After a block that can leave it stays: it is the other
    # branch.
    def idle(keys)
      keys.select do |key|
        file, line, column, = key
        block = keys.find { |other| other[0] == file && other[3] == line && other[4] == column }
        lines(file).fetch(line - 1, "").byteslice(0, column - 1).to_s.scrub.match?(CONDITION) ||
          text(key).delete("})").strip.empty? || (block && !text(block).match?(LEAVES))
      end
    end

    def lines(file)
      @lines[file] ||= File.readlines(File.join(@sources, file), chomp: true, encoding: "UTF-8")
    end

    # The compiler counts columns in bytes, and a line with ⌘ in it has more bytes than characters.
    def text(key)
      file, line, column, end_line, end_column = key
      rows = lines(file)[(line - 1)..(end_line - 1)].dup
      rows[-1] = rows[-1].byteslice(0, end_column - 1).to_s
      rows[0] = rows[0].byteslice((column - 1)..-1).to_s
      rows.join("\n").scrub
    end

    # The type a line is declared in: the last `struct`, `class`, `enum` or `extension` that starts a line above it.
    def owner(file, line)
      lines(file).first(line).reverse_each do |row|
        match = row.match(TYPE)
        return match[1] if match
      end
      File.basename(file, ".swift")
    end

    # A block is shown by the line that opens it (`if model.fragments.isEmpty {`); anything smaller, such as one side
    # of a `?:` or the code after an early return, by its own first line.
    def code(key)
      file, line, column, = key
      first = lines(file).fetch(line - 1, "")
      return first.strip if first.byteslice(column - 1, 1) == "{"

      row = text(key).each_line.map(&:strip).find { |candidate| !candidate.empty? }.to_s
      row.length > 80 ? "#{row[0, 79]}…" : row
    end
  end
end
