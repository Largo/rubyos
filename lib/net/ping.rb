# Sends ICMP echo requests to a host, one a second, and says how long each
# answer took. The timer ticks 100 times a second, so times are in steps of
# 10 ms: an answer within the same tick reads "under 10 ms".
class Ping < NetOperation
  INTERVAL_TICKS = 100
  PATIENCE_TICKS = 200 # for the last answer

  attr_reader :sent, :answers

  def initialize(network, host, count)
    super(network)
    @host = host
    @count = count
    @lookup = network.start(DnsLookup.new(network, host))
    @identifier = HW.hw_ticks & 0xFFFF
    @sent = 0
    @answers = 0
    @sent_at = []
    @answered = []
    @started = false
  end

  def step
    return if done? || !@lookup.done?
    return stop(@lookup.error) if @lookup.failed?

    start unless @started
    send_next if @sent < @count && (@sent == 0 || HW.hw_ticks - @sent_at[@sent - 1] >= INTERVAL_TICKS)
    stop_with_summary if @sent == @count && (@answers == @count || HW.hw_ticks - @sent_at[@sent - 1] > PATIENCE_TICKS)
  end

  # Network tells every Ping about every echo reply
  def answered(identifier, sequence)
    return if identifier != @identifier || sequence >= @sent || @answered[sequence]

    @answered[sequence] = true
    @answers += 1
    ticks = HW.hw_ticks - @sent_at[sequence]
    time = ticks == 0 ? 'under 10 ms' : "#{ticks * 10} ms"
    say "answer from #{IPv4.text(@lookup.address)}: seq=#{sequence} time=#{time}"
  end

  def cancel
    @lookup.cancel
    @network.unwatch_echoes(self)
    stop_with_summary unless done? || @sent == 0
    super
  end

  private

  def start
    @started = true
    @network.watch_echoes(self)
    say "PING #{@host} (#{IPv4.text(@lookup.address)})"
  end

  def send_next
    @sent_at << HW.hw_ticks
    @answered << false
    @network.send_echo(@lookup.address, @identifier, @sent)
    @sent += 1
  end

  def stop(reason)
    @network.unwatch_echoes(self)
    give_up(reason)
  end

  def stop_with_summary
    @network.unwatch_echoes(self)
    say "#{@sent} sent, #{@answers} answered"
    finish
  end
end
