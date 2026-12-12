# The compression of the X-ray data (tools/xray.rb packs, the kernel only
# unpacks). Packed bytes are a row of runs, each led by one byte:
#   0..127    that many bytes plus one follow, to copy as they are
#   128..255  repeat bytes already written: the count is the byte minus 124
#             (4 to 131), and the two bytes after it say how far back they
#             start (low byte first, 1 to 65535)
module XrayPack
  LITERAL_LIMIT = 128
  MIN_REPEAT = 4
  MAX_REPEAT = MIN_REPEAT + 127

  # the bytes that packed stands for (both are Arrays of Integers)
  def self.unpack(packed)
    out = []
    at = 0
    size = packed.size
    while at < size
      lead = packed[at]
      at += 1
      if lead < LITERAL_LIMIT
        stop = at + lead + 1
        while at < stop
          out << packed[at]
          at += 1
        end
      else
        from = out.size - (packed[at] | (packed[at + 1] << 8))
        at += 2
        stop = from + lead - LITERAL_LIMIT + MIN_REPEAT
        while from < stop
          out << out[from]
          from += 1
        end
      end
    end
    out
  end
end
