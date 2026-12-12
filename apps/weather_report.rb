# What wttr.in says about a place, for the Weather app and the Terminal's
# weather command.
#
# The service answers a program with a line of text and a web browser with
# a web page around the same line. In the browser RubyOS's requests are made
# by the page (web/net.js), so there it is the web page that arrives.
module WeatherReport
  ADDRESS = 'http://wttr.in/%s?format=%s'.freeze
  # where the line stands in the web page
  LINE_START = '<div class="term-container">'.freeze
  LINE_END = '</div>'.freeze

  # the address to ask for a place; format is wttr.in's, as in "%l: %C, %t"
  def self.address(place, format)
    format(ADDRESS, in_address(place), in_address(format))
  end

  # text as a web address can hold it: + for a space, %C3%BC for an ü
  def self.in_address(text)
    text.bytes.map do |byte|
      if byte == 32 then '+'
      elsif address_letter?(byte) then byte.chr
      else format('%%%02X', byte)
      end
    end.join
  end

  def self.address_letter?(byte)
    digit = byte.between?(48, 57)
    letter = byte.between?(65, 90) || byte.between?(97, 122)
    digit || letter || [44, 45, 46].include?(byte) # , - .
  end

  # the line of the answer, out of the web page when there is one around it
  def self.line(body)
    start = body.index(LINE_START)
    return body.strip if start.nil?

    start += LINE_START.size
    finish = body.index(LINE_END, start) || body.size
    without_character_codes(body[start, finish - start]).strip
  end

  # "km&#47;h" → "km/h"
  def self.without_character_codes(text)
    pieces = text.split('&#')
    plain = pieces[0].to_s.dup
    pieces.drop(1).each do |piece|
      code_end = piece.index(';') || 0
      plain << piece[0, code_end].to_i.chr << piece[code_end + 1, piece.size].to_s
    end
    plain
  end
end
