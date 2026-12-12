# The Terminal's tcpdump: prints a line for every Ethernet frame the network
# stack receives or sends, as it happens, until Ctrl+C or a second tcpdump.
# The prompt stays usable meanwhile, so `tcpdump` and then `ping 10.0.2.2`
# or `weather Tokyo` shows the packets of that command.
#
#   tcpdump            every frame
#   tcpdump dns        only DNS; the words are those of PacketFilter (lib/net/capture.rb)
#   tcpdump tcp 80
class Terminal
  # tcpdump while one runs stops it; with a filter it starts again with that one
  def ran_capture?(command, args)
    return false unless command == 'tcpdump'

    was_dumping = dumping?
    stop_dump if was_dumping
    start_dump(args.join(' ')) unless was_dumping && args.empty?
    true
  end

  def dumping? = !@dump_filter.nil?

  def start_dump(words)
    return puts_line('No network card.', Theme::YELLOW) unless RubyOS.net.present?

    filter = PacketFilter.new(words)
    unless filter.problem.empty?
      return puts_line("tcpdump: what is “#{filter.problem}”? It knows: #{PacketFilter::WORDS}", Theme::YELLOW)
    end

    capture = RubyOS.net.capture
    capture.watch
    @dump_filter = filter
    @dump_from = capture.count
    @dumped = 0
    puts_line('Listening on the network card. Ctrl+C or tcpdump stops; the Wire app shows more.', Theme::DIM)
  end

  def stop_dump
    RubyOS.net.capture.unwatch
    @dump_filter = nil
    puts_line("#{@dumped} #{@dumped == 1 ? 'frame' : 'frames'} printed.", Theme::DIM)
  end

  # every frame of the desktop: the frames that passed since the last one
  def dump_frames
    RubyOS.net.capture.after(@dump_from).each do |frame|
      @dump_from = frame.number
      next unless @dump_filter.matches?(frame)

      @dumped += 1
      puts_line(Terminal.dump_line(frame), ProtocolColor.of(frame.protocol))
    end
  end

  # "12.345 out DNS   10.0.2.15 → 10.0.2.3  Question: the address of wttr.in?"
  def self.dump_line(frame)
    PacketDissector.describe(frame)
    bytes = frame.bytes
    format('%s %-3s %-5s %s → %s  %s', frame.time, frame.direction, frame.protocol,
           PacketDissector.source(bytes), PacketDissector.destination(bytes), frame.summary)
  end
end
