# Dates as seconds since 1970-01-01 00:00 UTC, the way the network counts time
module UnixTime
  SECONDS_PER_DAY = 86_400

  def self.from_utc(year, month, day, hour, minute, second)
    days = 0
    (1970...year).each { |earlier| days += Clock.leap?(earlier) ? 366 : 365 }
    (1...month).each { |earlier| days += Clock.days_in(year, earlier) }
    ((days + day - 1) * SECONDS_PER_DAY) + (hour * 3600) + (minute * 60) + second
  end

  # what the hardware clock says, which keeps UTC
  def self.of_hardware_clock
    from_utc(2000 + Clock.cmos(9), Clock.cmos(8), Clock.cmos(7), Clock.cmos(4), Clock.cmos(2), Clock.cmos(0))
  end

  # "2026-12-12 13:20:11"
  def self.text(seconds)
    days = seconds / SECONDS_PER_DAY
    year = 1970
    while days >= (Clock.leap?(year) ? 366 : 365)
      days -= Clock.leap?(year) ? 366 : 365
      year += 1
    end
    month = 1
    while days >= Clock.days_in(year, month)
      days -= Clock.days_in(year, month)
      month += 1
    end
    time = seconds % SECONDS_PER_DAY
    format('%04d-%02d-%02d %02d:%02d:%02d', year, month, days + 1, time / 3600, (time / 60) % 60, time % 60)
  end
end

# Asks a time server what time it is (NTP, over UDP) and compares the
# answer with the hardware clock.
class TimeQuery < NetOperation
  SERVER_PORT = 123
  MESSAGE_BYTES = 48
  CLIENT_VERSION_4 = 0x23
  SERVER_TIME_AT = 40 # when the server sent its answer: seconds since 1900
  FROM_1900_TO_1970 = 2_208_988_800
  PATIENCE_TICKS = 300

  # seconds since 1970, and how far the hardware clock is ahead of it; once done?
  attr_reader :seconds, :clock_ahead

  def initialize(network, server)
    super(network)
    @server = server
    @lookup = network.start(DnsLookup.new(network, server))
    @socket = network.open_udp(network.next_port)
    @asked_at = -1
    @seconds = 0
    @clock_ahead = 0
  end

  def step
    return if done? || !@lookup.done?
    return stop(@lookup.error) if @lookup.failed?

    ask if @asked_at < 0
    return take(@socket.take.payload) if @socket.waiting?

    stop("#{@server} did not answer") if HW.hw_ticks - @asked_at > PATIENCE_TICKS
  end

  def cancel
    @lookup.cancel
    @socket.close
    super
  end

  private

  def ask
    @asked_at = HW.hw_ticks
    message = [CLIENT_VERSION_4]
    NetBytes.push_zeros(message, MESSAGE_BYTES - 1)
    @socket.send_to(@lookup.address, SERVER_PORT, message)
  end

  def take(message)
    return if message.size < MESSAGE_BYTES

    @seconds = NetBytes.u32(message, SERVER_TIME_AT) - FROM_1900_TO_1970
    @clock_ahead = UnixTime.of_hardware_clock - @seconds
    say "#{@server} (#{IPv4.text(@lookup.address)}) says it is #{UnixTime.text(@seconds)} UTC"
    say clock_comparison
    @socket.close
    finish
  end

  def clock_comparison
    return 'The hardware clock agrees to the second.' if @clock_ahead == 0

    "The hardware clock is #{@clock_ahead.abs} s #{@clock_ahead > 0 ? 'ahead' : 'behind'}."
  end

  def stop(reason)
    @socket.close
    give_up(reason)
  end
end
