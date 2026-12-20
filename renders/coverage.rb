# frozen_string_literal: true

require "json"

module Renders
  class Coverage
    Region = Struct.new(
      :file, :line, :column, :end_line, :end_column, :owner, :code, :drawn_by, :ran_at_launch, :ran_between_pictures,
      :whole_function,
      keyword_init: true
    ) do
      def to_s
        "#{file}:#{line}"
      end

      def holds?(other)
        file == other.file && ([line, column] <=> [other.line, other.column]) <= 0 &&
          ([end_line, end_column] <=> [other.end_line, other.end_column]) >= 0
      end

      def at_launch?
        drawn_by.empty? && ran_at_launch && whole_function
      end

      def drawn?
        !drawn_by.empty? || at_launch?
      end

      def why
        return "ran only as the app launched, before any picture" if ran_at_launch
        return "ran only on the way between two pictures: no picture's last step drew it" if ran_between_pictures

        "never ran"
      end

      def to_h
        {
          "file" => file, "line" => line, "column" => column, "owner" => owner, "code" => code,
          "drawn_by" => drawn_by, "at_launch" => at_launch?
        }
      end
    end

    VIEW = /^\s*var body: some /.freeze
    TYPE = /^(?:(?:private|fileprivate|public|final|@\w+)\s+)*(?:struct|class|enum|actor|extension)\s+([\w.]+)/.freeze
    LEAVES = /\b(?:return|throw|break|continue)\b/.freeze
    CONDITION = /\b(?:if|guard|while|switch)\s*\z/.freeze
    CODE_REGION = 0

    def self.view_files(root, under: "Fragments")
      Dir.glob(File.join(under, "**", "*.swift"), base: root).sort.select do |file|
        File.read(File.join(root, file), encoding: "UTF-8").match?(VIEW)
      end
    end

    def self.handler?(function)
      function.match?(/\)(?: async)?(?: throws)? -> \(\)(?: in |\z)/)
    end

    attr_reader :captures, :regions

    def initialize(exports, pictures:, root:, views:, sources: root)
      @captures = exports.map(&:first) & pictures
      @sources = sources
      @lines = {}
      ran_at_launch = {}
      ran_between_pictures = {}
      before = {}
      drawn = Hash.new { |hash, key| hash[key] = [] }
      whole_function = {}
      exports.each_with_index do |(name, path), index|
        counts = counts(JSON.parse(File.read(path, encoding: "UTF-8")), root, views, whole_function)
        counts.each do |key, count|
          next unless count > before.fetch(key, 0)

          if pictures.include?(name) then drawn[key] << name
          elsif index.zero? then ran_at_launch[key] = true
          else ran_between_pictures[key] = true
          end
        end
        before = counts
      end
      in_file_order = whole_function.keys.sort_by do |file, line, column, last, last_column|
        [file, line, column, -last, -last_column]
      end
      @regions = (in_file_order - no_variants(in_file_order)).map do |key|
        file, line, column, end_line, end_column = key
        Region.new(
          file: file, line: line, column: column, end_line: end_line, end_column: end_column,
          owner: owner(file, line), code: code(key), drawn_by: drawn[key],
          ran_at_launch: ran_at_launch.fetch(key, false),
          ran_between_pictures: ran_between_pictures.fetch(key, false), whole_function: whole_function[key])
      end
    end

    def gaps
      undrawn = regions.reject(&:drawn?)
      undrawn.reject { |region| undrawn.any? { |other| !other.equal?(region) && other.holds?(region) } }
    end

    def parent(region)
      regions.select { |other| !other.equal?(region) && other.holds?(region) }.last
    end

    private

    def counts(export, root, views, whole_function)
      counts = Hash.new(0)
      export.fetch("data").flat_map { |data| data.fetch("functions") }.each do |function|
        next if self.class.handler?(function.fetch("name"))

        function.fetch("regions").each_with_index do |(line, column, end_line, end_column, count, file, _, kind), index|
          next unless kind == CODE_REGION

          path = function.fetch("filenames").fetch(file).delete_prefix("#{root}/")
          next unless views.include?(path)

          key = [path, line, column, end_line, end_column]
          whole_function[key] ||= index.zero?
          counts[key] += count
        end
      end
      counts
    end

    def no_variants(keys)
      keys.select { |key| condition?(key) || no_code?(key) || after_a_block_that_stays?(key, keys) }
    end

    def condition?(key)
      file, line, column, = key
      lines(file).fetch(line - 1, "").byteslice(0, column - 1).to_s.scrub.match?(CONDITION)
    end

    def no_code?(key)
      text(key).delete("})").strip.empty?
    end

    def after_a_block_that_stays?(key, keys)
      file, line, column, = key
      block = keys.find { |other| other[0] == file && other[3] == line && other[4] == column }
      !block.nil? && !text(block).match?(LEAVES)
    end

    def lines(file)
      @lines[file] ||= File.readlines(File.join(@sources, file), chomp: true, encoding: "UTF-8")
    end

    def text(key)
      file, line, column, end_line, end_column = key
      rows = lines(file)[(line - 1)..(end_line - 1)].dup
      rows[-1] = rows[-1].byteslice(0, end_column - 1).to_s
      rows[0] = rows[0].byteslice((column - 1)..-1).to_s
      rows.join("\n").scrub
    end

    def owner(file, line)
      lines(file).first(line).reverse_each do |row|
        match = row.match(TYPE)
        return match[1] if match
      end
      File.basename(file, ".swift")
    end

    def code(key)
      file, line, column, = key
      first = lines(file).fetch(line - 1, "")
      return first.strip if first.byteslice(column - 1, 1) == "{"

      row = text(key).each_line.map(&:strip).find { |candidate| !candidate.empty? }.to_s
      row.length > 80 ? "#{row[0, 79]}…" : row
    end
  end
end
