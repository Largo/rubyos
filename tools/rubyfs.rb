#!/usr/bin/env ruby
# Looks into a RubyOS disk image from the host, with the code RubyOS itself
# uses (lib/rubyfs.rb). Only while RubyOS is not running on the image.
#
#   tools/rubyfs.rb build/disk.img ls
#   tools/rubyfs.rb build/disk.img cat NAME
#   tools/rubyfs.rb build/disk.img put NAME < file
#   tools/rubyfs.rb build/disk.img rm NAME
require_relative '../lib/ata'
require_relative '../lib/rubyfs'

# a disk image file with AtaDisk's interface
class ImageDisk
  SECTOR_BYTES = AtaDisk::SECTOR_BYTES

  def initialize(path)
    @image = File.open(path, 'r+b')
  end

  def present? = true
  def failed? = false
  def sectors = @image.size / SECTOR_BYTES
  def flush = @image.flush

  def read(lba, count, bytes, offset)
    @image.seek(lba * SECTOR_BYTES)
    sectors = @image.read(count * SECTOR_BYTES).to_s.ljust(count * SECTOR_BYTES, "\0")
    bytes[offset, sectors.bytesize] = sectors.bytes
  end

  def write(lba, count, bytes, offset)
    @image.seek(lba * SECTOR_BYTES)
    @image.write(bytes[offset, count * SECTOR_BYTES].pack('C*'))
  end
end

# the commands of this tool on one mounted volume
class ImageVolume
  STATES = { RubyFS::FOREIGN => 'not a RubyOS disk', RubyFS::DAMAGED => 'a damaged RubyOS disk' }.freeze
  REFUSALS = { RubyFS::NO_SPACE => 'disk full', RubyFS::DIRECTORY_FULL => 'directory full',
               RubyFS::BAD_NAME => 'name empty or too long' }.freeze

  def initialize(path)
    @volume = RubyFS.new(ImageDisk.new(path))
    state = @volume.mount
    abort "#{path}: #{STATES.fetch(state, 'unusable')}" unless state == RubyFS::READY
  end

  def ls
    used_slots.each { |slot| puts format('%8d  %s', @volume.read_file(slot).bytesize, @volume.name_at(slot)) }
    puts "#{@volume.free_bytes / 1024} KB free of #{@volume.capacity_bytes / 1024} KB"
  end

  def cat(name)
    slot = used_slots.find { |used| @volume.name_at(used) == name } or abort "no file #{name}"
    text = @volume.read_file(slot)
    abort "#{name}: contents do not match their checksum" unless @volume.intact?(slot, text)
    $stdout.binmode.write(text)
  end

  def put(name)
    answer = @volume.begin_save(name, $stdin.binmode.read)
    abort "#{name}: #{REFUSALS[answer]}" unless answer == RubyFS::STARTED
    @volume.save_step while @volume.saving?
    @volume.flush
  end

  def rm(name)
    @volume.remove(name)
    @volume.flush
  end

  private

  def used_slots = (0...RubyFS::MAX_FILES).reject { |slot| @volume.name_at(slot).empty? }
end

USAGE = 'usage: tools/rubyfs.rb IMAGE ls | cat NAME | put NAME | rm NAME'.freeze
image, command, name = ARGV
abort USAGE unless image && %w[ls cat put rm].include?(command) && (command == 'ls' || name)
volume = ImageVolume.new(image)
command == 'ls' ? volume.ls : volume.public_send(command, name)
