# One TCP connection that we opened: a stream of bytes each way, which TCP
# keeps whole and in order over packets that may get lost.
#
# Every byte has a sequence number. Each side says which number it expects
# next, and what was sent and not confirmed in time is sent again. This is a
# small TCP: it opens connections but accepts none, takes data only in
# order, and resends on a fixed timer.
class TcpConnection
  FIN = 0x01
  SYN = 0x02
  RST = 0x04
  PUSH = 0x08
  ACK = 0x10

  SEGMENT_BYTES = 1460 # what fits an Ethernet frame after the IP and TCP headers
  WINDOW = 65_535 # how much we say we can take at once
  IN_FLIGHT_BYTES = 4 * SEGMENT_BYTES # what we send before waiting for a confirmation
  SEGMENT_OPTION = [2, 4, SEGMENT_BYTES >> 8, SEGMENT_BYTES & 0xFF].freeze
  NO_OPTIONS = [].freeze
  RESEND_TICKS = 100
  TRIES = 6
  SEQUENCE_SPACE = 0x1_0000_0000

  CLOSED = 0
  OPENING = 1 # our SYN is out
  OPEN = 2

  # received: the bytes that arrived, as a String that the reader may empty
  attr_reader :local_port, :remote, :remote_port, :receive_next, :received, :error

  def initialize(network, local_port, remote, remote_port)
    @network = network
    @local_port = local_port
    @remote = remote
    @remote_port = remote_port
    @state = CLOSED
    @first_unconfirmed = (HW.hw_ticks * 64_021) & 0xFFFFFFFF # where our numbers start
    @send_next = @first_unconfirmed
    @unconfirmed = [] # the bytes from @first_unconfirmed on that the other side has not confirmed
    @closing = false # close was called: FIN goes out after the last byte
    @fin_sent = false
    @fin_confirmed = false
    @receive_next = 0
    @received = +''
    @remote_finished = false
    @remote_window = SEGMENT_BYTES
    @sent_at = 0
    @tries = 0
    @error = ''
  end

  def open
    @state = OPENING
    send_syn
  end

  def open? = @state == OPEN
  def failed? = !@error.empty?

  # the other side has sent everything it had and closed its direction
  def remote_finished? = @remote_finished

  # did it end where an attacker could have cut it off? TCP alone cannot tell (TlsConnection can)
  def cut_off? = false

  # TLS version, cipher and certificate, on a connection that has them
  def about = ''

  # nothing more will happen on it: the network forgets it
  def gone? = failed? || (@fin_confirmed && @remote_finished)

  def serves?(port, address, port_there)
    port == @local_port && address == @remote && port_there == @remote_port
  end

  def write(text)
    text.each_byte { |byte| @unconfirmed << byte }
    send_what_fits if open?
  end

  # no more to send; what the other side still sends keeps arriving
  def close
    @closing = true
    send_what_fits if open?
  end

  # drops the connection at once and tells the other side
  def abort
    return if failed?

    @network.send_tcp(self, @send_next, RST | ACK, NO_OPTIONS, NO_OPTIONS) if @state != CLOSED
    give_up('given up')
  end

  # resends what was not confirmed in time
  def step
    return if failed? || @state == CLOSED || !waiting_for_confirmation?
    return if HW.hw_ticks - @sent_at < RESEND_TICKS

    @tries += 1
    return give_up(@state == OPENING ? 'no answer' : 'the connection timed out') if @tries >= TRIES

    resend
  end

  # a segment from the other side
  def segment(sequence, confirmed, flags, window, payload)
    return if failed? || @state == CLOSED
    return reset_received if flags & RST != 0
    return answer_to_syn(sequence, confirmed, flags, window) if @state == OPENING

    take_confirmation(confirmed, window) if flags & ACK != 0
    take_data(sequence, flags, payload)
    send_what_fits
  end

  private

  def waiting_for_confirmation?
    @state == OPENING || !@unconfirmed.empty? || (@fin_sent && !@fin_confirmed)
  end

  def give_up(reason)
    @error = reason
    @state = CLOSED
  end

  def reset_received
    give_up(@state == OPENING ? 'connection refused' : 'connection reset')
  end

  # how far a is ahead of b, on numbers that wrap around
  def ahead(first, second)
    difference = (first - second) & 0xFFFFFFFF
    difference >= 0x8000_0000 ? difference - SEQUENCE_SPACE : difference
  end

  def send_syn
    @sent_at = HW.hw_ticks
    @network.send_tcp(self, @first_unconfirmed, SYN, SEGMENT_OPTION, NO_OPTIONS)
  end

  def answer_to_syn(sequence, confirmed, flags, window)
    return if flags & (SYN | ACK) != (SYN | ACK) || confirmed != ((@first_unconfirmed + 1) & 0xFFFFFFFF)

    @receive_next = (sequence + 1) & 0xFFFFFFFF
    @first_unconfirmed = confirmed
    @send_next = confirmed
    @remote_window = window
    @state = OPEN
    @tries = 0
    send_flags(ACK)
    send_what_fits
  end

  def take_confirmation(confirmed, window)
    @remote_window = window
    newly = ahead(confirmed, @first_unconfirmed)
    return if newly <= 0 || ahead(confirmed, @send_next) > 0

    data_bytes = [newly, @unconfirmed.size].min
    @unconfirmed.shift(data_bytes)
    @fin_confirmed = true if @fin_sent && newly > data_bytes
    @first_unconfirmed = confirmed
    @tries = 0
    @sent_at = HW.hw_ticks
  end

  # Only what continues the stream is taken; anything else gets the same
  # answer again, which tells the sender where we are.
  def take_data(sequence, flags, payload)
    in_order = sequence == @receive_next
    if in_order && !@remote_finished
      payload.each { |byte| @received << byte.chr }
      @receive_next = (@receive_next + payload.size) & 0xFFFFFFFF
      if flags & FIN != 0
        @receive_next = (@receive_next + 1) & 0xFFFFFFFF
        @remote_finished = true
      end
    end
    send_flags(ACK) if !payload.empty? || flags & FIN != 0
  end

  def send_flags(flags)
    @network.send_tcp(self, @send_next, flags, NO_OPTIONS, NO_OPTIONS)
  end

  # sends data that has not been sent yet, as far as the other side's window allows, then FIN
  def send_what_fits
    limit = [@remote_window, IN_FLIGHT_BYTES].min
    sent = ahead(@send_next, @first_unconfirmed)
    while sent < @unconfirmed.size && sent < limit
      count = [@unconfirmed.size - sent, SEGMENT_BYTES, limit - sent].min
      @network.send_tcp(self, @send_next, ACK | PUSH, NO_OPTIONS, @unconfirmed[sent, count])
      @send_next = (@send_next + count) & 0xFFFFFFFF
      sent += count
      @sent_at = HW.hw_ticks
    end
    send_fin if @closing && !@fin_sent && sent == @unconfirmed.size
  end

  def send_fin
    @network.send_tcp(self, @send_next, FIN | ACK, NO_OPTIONS, NO_OPTIONS)
    @send_next = (@send_next + 1) & 0xFFFFFFFF
    @fin_sent = true
    @sent_at = HW.hw_ticks
  end

  # goes back to the first byte that was not confirmed
  def resend
    return send_syn if @state == OPENING

    @send_next = @first_unconfirmed
    @fin_sent = false if @fin_sent && !@fin_confirmed
    @sent_at = HW.hw_ticks
    send_what_fits
  end
end
