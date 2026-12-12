# The packing side of lib/xray_pack.rb, for tools/xray.rb: it looks for the
# longest earlier copy of what comes next, among the last places where the
# same four bytes stood.
module XrayPack
  MAX_DISTANCE = 65_535
  PLACES_KEPT = 48

  def self.pack(bytes)
    packer = Packer.new(bytes)
    packer.run
    packer.out
  end

  class Packer
    attr_reader :out

    def initialize(bytes)
      @bytes = bytes
      @out = []
      @places = Hash.new { |hash, key| hash[key] = [] }
      @literals = []
    end

    def run
      pos = 0
      while pos < @bytes.size
        length, distance = longest_repeat(pos)
        if length >= MIN_REPEAT
          flush_literals
          @out.push(LITERAL_LIMIT + length - MIN_REPEAT, distance & 0xFF, distance >> 8)
          length.times { |step| remember(pos + step) }
          pos += length
        else
          @literals << @bytes[pos]
          remember(pos)
          pos += 1
        end
      end
      flush_literals
    end

    private

    def key(pos) = @bytes[pos] | (@bytes[pos + 1] << 8) | (@bytes[pos + 2] << 16) | (@bytes[pos + 3] << 24)

    def remember(pos)
      return if pos + MIN_REPEAT > @bytes.size

      places = @places[key(pos)]
      places << pos
      places.shift if places.size > PLACES_KEPT
    end

    def longest_repeat(pos)
      return [0, 0] if pos + MIN_REPEAT > @bytes.size

      best = 0
      best_from = 0
      @places[key(pos)].reverse_each do |from|
        break if pos - from > MAX_DISTANCE

        length = common_length(from, pos)
        next unless length > best

        best = length
        best_from = from
      end
      [best, pos - best_from]
    end

    def common_length(from, pos)
      length = 0
      limit = [MAX_REPEAT, @bytes.size - pos].min
      length += 1 while length < limit && @bytes[from + length] == @bytes[pos + length]
      length
    end

    def flush_literals
      @literals.each_slice(LITERAL_LIMIT) { |run| @out.push(run.size - 1, *run) }
      @literals = []
    end
  end
end
