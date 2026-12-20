# frozen_string_literal: true

require "digest"

module CI
  # A build kept from another run tells a file that changed from one that didn't by its modification time, and a
  # fresh checkout gives every file the moment it was checked out. This gives each file a time made from what is in
  # it, and each folder one made from the names in it, so two checkouts agree on everything that is the same, and a
  # build kept from one rebuilds in the other only what changed.
  #
  #   ruby ci/mtimes.rb [FOLDER]   every file and folder under FOLDER (the checkout's root by default), but what git
  #                                and the builds keep: .git, build, tmp, .build
  module Mtimes
    SKIP = %w[.git build tmp .build].freeze
    # The times fall in eight and a half years from here: long before any checkout, and far enough apart that two
    # contents get the same one about once in 270 million.
    EPOCH = Time.utc(2001, 1, 1).to_i
    SPAN = 2**28

    module_function

    # The time for something whose contents (a file's bytes, a folder's names) are `content`.
    def time(content)
      Time.at(EPOCH + (Digest::SHA256.digest(content).unpack1("N") % SPAN))
    end

    # Sets the time of every file and folder under `root`, `root` itself included, and returns how many.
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

    # The names in the folder at `path`, sorted, without the ones it skips.
    def children(path)
      (Dir.children(path) - SKIP).sort
    end

    # Yields every file and folder under `path` with its stat, folders after what is in them. Links are left alone.
    def walk(path, &block)
      stat = File.lstat(path)
      return if stat.symlink?

      children(path).each { |name| walk(File.join(path, name), &block) } if stat.directory?
      yield path, stat if stat.directory? || stat.file?
    end
  end
end

if $PROGRAM_NAME == __FILE__
  root = ARGV.fetch(0) { File.expand_path("..", __dir__) }
  puts "#{CI::Mtimes.set(root)} files and folders timed by their contents"
end
