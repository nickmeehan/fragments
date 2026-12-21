# frozen_string_literal: true

require_relative "picture"

module Renders
  Screen = Struct.new(:name, :answer, :difference, keyword_init: true) do
    def head
      File.join("head", "#{name}.png") unless answer == "removed"
    end

    def base
      File.join("base", "#{name}.png") if ["changed", "removed", "no change"].include?(answer)
    end
  end

  module Screens
    ANSWERS = ["changed", "net new", "removed", "no change"].freeze

    def self.sort(directory, order: [])
      head = names(File.join(directory, "head"))
      base = File.directory?(File.join(directory, "base")) ? names(File.join(directory, "base")) : nil
      all = (head | (base || [])).sort_by { |name| [order.index(name) || order.size, name] }
      all.map do |name|
        next Screen.new(name: name) unless base
        next Screen.new(name: name, answer: "net new") unless base.include?(name)
        next Screen.new(name: name, answer: "removed") unless head.include?(name)

        difference = differ(File.join(directory, "head", "#{name}.png"), File.join(directory, "base", "#{name}.png"))
        Screen.new(name: name, answer: difference ? "changed" : "no change", difference: difference)
      end
    end

    def self.names(directory)
      return [] unless File.directory?(directory)

      Dir.children(directory).grep(/\.png\z/).map { |file| File.basename(file, ".png") }
    end

    def self.differ(head, base)
      return nil if File.binread(head) == File.binread(base)

      Picture.read(head).difference(Picture.read(base))
    end
  end
end
