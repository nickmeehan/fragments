# frozen_string_literal: true

require_relative "picture"

module Renders
  # One capture, and the answer its pixels give when the PR's picture is held against the base branch's.
  Screen = Struct.new(:name, :answer, :difference, keyword_init: true) do
    # Where each picture is, from the renders folder: this branch's, and the base branch's.
    def head
      File.join("head", "#{name}.png") unless answer == "removed"
    end

    def base
      File.join("base", "#{name}.png") if ["changed", "removed", "no change"].include?(answer)
    end
  end

  module Screens
    # Every capture lands in exactly one, listed in the order a reader needs them.
    ANSWERS = ["changed", "net new", "removed", "no change"].freeze

    # Sorts the captures under `directory`: head/*.png are this branch's, base/*.png the base branch's. Without a
    # base there is nothing to answer, and each screen's answer is nil. `order` is the tour's, for the screens it
    # names; the rest follow by name.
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
