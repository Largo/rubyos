# The Terminal's network commands. Each starts an operation of lib/net, and
# the Terminal prints the operation's messages as they come, every frame,
# while the prompt stays usable. Ctrl+C stops the operation.
class Terminal
  WEATHER_FORMAT = '%l: %C, %t'.freeze
  TIME_SERVER = 'pool.ntp.org'.freeze
  PINGS = 4
  LONGEST_PRINTED_ANSWER = 200 # lines

  def ran_network?(command, args)
    case command
    when 'ifconfig' then show_network
    when 'ping' then follow(Ping.new(RubyOS.net, args[0] || IPv4.text(RubyOS.net.gateway), PINGS))
    when 'host' then follow(DnsLookup.new(RubyOS.net, args[0].to_s))
    when 'curl' then curl(args)
    when 'weather' then follow_weather(args.join(' '))
    when 'ntp' then follow(TimeQuery.new(RubyOS.net, args[0] || TIME_SERVER))
    else return false
    end
    true
  end

  def following? = !@operation.nil?

  def show_network
    net = RubyOS.net
    return puts_line('No network card.', Theme::YELLOW) unless net.present?

    puts_line("card      #{net.card_name}, #{MacAddress.text(net.mac)}")
    puts_line("address   #{net.up? ? IPv4.text(net.address) : 'none yet (asking by DHCP)'}")
    if net.up?
      puts_line("netmask   #{IPv4.text(net.netmask)}")
      puts_line("gateway   #{IPv4.text(net.gateway)}")
      puts_line("DNS       #{IPv4.text(net.dns_server)}")
    end
    puts_line("frames    #{net.frames_in} in, #{net.frames_out} out")
  end

  def follow(operation)
    return puts_line('No network card.', Theme::YELLOW) unless RubyOS.net.present?

    stop_following if following?
    @operation = RubyOS.net.start(operation)
    @printed_messages = 0
  end

  # curl [-v] URL
  def curl(args)
    follow_request(args.reject { |argument| argument == '-v' }[0].to_s)
    @verbose = following? && args.include?('-v')
  end

  # an address without http:// gets one, as curl does
  def follow_request(url)
    url = "http://#{url}" unless url.include?('://')
    request = HttpRequest.new(RubyOS.net, url)
    follow(request)
    @request = request if following?
  end

  def follow_weather(place)
    follow_request(WeatherReport.address(place, WEATHER_FORMAT))
    @weather = following?
  end

  # Ctrl+C
  def stop_following
    @operation.cancel
    print_new_messages
    puts_line('^C', Theme::DIM)
    forget_operation
  end

  # every frame: what the operation has said since the last one, and at the end how it went
  def follow_operation
    print_new_messages
    return unless @operation.done?

    if @operation.failed?
      puts_line(@operation.error, Theme::YELLOW)
    elsif !@request.nil?
      print_answer(@request)
    end
    forget_operation
  end

  def print_new_messages
    messages = @operation.messages
    while @printed_messages < messages.size
      puts_line(messages[@printed_messages])
      @printed_messages += 1
    end
  end

  def print_answer(request)
    puts_line(request.security.empty? ? "#{request.url}: no TLS in RubyOS" : request.security, Theme::DIM) if @verbose
    puts_line("HTTP #{request.status}, #{request.body.bytesize} bytes", Theme::DIM) if request.status != 200
    lines = (@weather ? WeatherReport.line(request.body) : request.body).split("\n")
    lines.first(LONGEST_PRINTED_ANSWER).each { |line| puts_line(line.chomp) }
    left_out = lines.size - LONGEST_PRINTED_ANSWER
    puts_line("... #{left_out} more lines", Theme::DIM) if left_out > 0
  end

  def forget_operation
    @operation = nil
    @request = nil
    @weather = false
    @verbose = false
  end
end
