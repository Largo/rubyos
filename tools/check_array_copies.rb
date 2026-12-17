#!/usr/bin/env ruby
# Fails when Spinel's C output copies an Array that the Ruby code shares.
#   ruby tools/check_array_copies.rb build/kernel_rb.c
#
# Spinel keeps an Array of Integers as plain machine words. When a method
# stores a value of unknown type into such an Array, or indexes it with one,
# Spinel first converts the Array into one of boxed values: a copy. Writes
# then land in the copy and are lost, and every call copies again. Paint's
# fill tool froze the desktop that way: it filled a copy of the picture and
# never saw a filled pixel.
#
# Converting a brand-new Array (a temporary in the C code) is harmless, so
# only conversions of anything else count.

CONVERSION = /Array_from_(?:int|float|str)_array\(([^;]*?)\)/
TEMPORARY = /\A_t\d+\z/

source_line = '?'
copies = []
File.foreach(ARGV.fetch(0)) do |line|
  source_line = "#{Regexp.last_match(2)}:#{Regexp.last_match(1)}" if line =~ /\A#line (\d+) "(.*)"/
  line.scan(CONVERSION) do |(converted)|
    copies << "#{source_line}  copies #{converted}" unless converted.match?(TEMPORARY)
  end
end

if copies.empty?
  puts 'ok: no shared Array is copied'
else
  puts 'Spinel copies an Array here, so writes to it are lost. Make the numbers'
  puts 'involved Integers (to_i) before the loop:'
  puts copies.uniq
  exit 1
end
