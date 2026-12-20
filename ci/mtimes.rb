# frozen_string_literal: true

require "digest"

module CI
  module Mtimes
    SKIP = %w[.git build tmp .build].freeze
    EPOCH = Time.utc(2001, 1, 1).to_i
    SPAN = 2**28

    module_function

    def time(content)
      Time.at(EPOCH + (Digest::SHA256.digest(content).unpack1("N") % SPAN))
    end

    def set(root)
      count = 0
      walk(root) do |path, stat|
        content = stat.directory? ? children(path).join("\n") : File.binread(path)
        stamp = time(content)
        File.utime(stamp, stamp, path)
        count += 1
      end
      count
    end

    def children(path)
      (Dir.children(path) - SKIP).sort
    end

    def walk(path, &block)
      stat = File.lstat(path)
      return if stat.symlink?

      children(path).each { |name| walk(File.join(path, name), &block) } if stat.directory?
      yield path, stat if stat.directory? || stat.file?
    end
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: ruby ci/mtimes.rb [FOLDER]" if ARGV.size > 1 || (ARGV[0] && !File.directory?(ARGV[0]))
  root = ARGV.fetch(0) { File.expand_path("..", __dir__) }
  puts "#{CI::Mtimes.set(root)} files and folders timed by their contents"
end
