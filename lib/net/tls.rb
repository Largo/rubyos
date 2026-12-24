# TLS, the S in HTTPS: the C functions of tls/tls.c, which has Mbed TLS do the
# cryptography, and a connection made of them.
module Tls
  ffi_func :hw_tls_state,   [], :long
  ffi_func :hw_tls_clock,   [:long], :void
  ffi_func :hw_tls_open,    [:str], :long
  ffi_func :hw_tls_arrived, %i[long long], :void
  ffi_func :hw_tls_to_send, [:long], :long
  ffi_func :hw_tls_server_closed, [:long], :void
  ffi_func :hw_tls_write,   %i[long long], :void
  ffi_func :hw_tls_read,    [:long], :long
  ffi_func :hw_tls_step,    [:long], :long
  ffi_func :hw_tls_error,   [:long], :str
  ffi_func :hw_tls_about,   [:long], :str
  ffi_func :hw_tls_goodbye, [:long], :void
  ffi_func :hw_tls_free,    [:long], :void

  # hw_tls_state
  ABSENT = -1 # in the browser, where the page makes the HTTPS connections (web/net.js)
  NO_RANDOMNESS_YET = 0 # the first seconds after the start, on a processor without a random number generator
  READY = 1

  # hw_tls_step
  HANDSHAKE = 0
  OPEN = 1
  ENDED = 2 # the server said goodbye: the answer is complete
  FAILED = 3

  def self.here? = Tls.hw_tls_state != ABSENT
  def self.ready? = Tls.hw_tls_state == READY
end

# A TCP connection with TLS over it, for whoever would use a TcpConnection:
# write, received, remote_finished?, close and abort mean the same. The
# server has to prove with a certificate that it is the host.
class TlsConnection < NetOperation
  # received: the decrypted bytes. about: version, cipher and who signed the certificate
  attr_reader :received, :about

  def initialize(network, host, connection)
    super(network)
    @host = host
    @connection = connection
    @session = 0 # of tls/tls.c; 0 before the start and after the end
    @unsent = +'' # written before the session was there
    @received = +''
    @about = ''
    @state = Tls::HANDSHAKE
    @remote_finished = false
  end

  def remote_finished? = @remote_finished

  # The TCP connection ended, but the server did not say that this is all:
  # somebody on the way may have cut the answer off.
  def cut_off? = @remote_finished && @state != Tls::ENDED

  def write(text)
    return text.each_byte { |byte| Tls.hw_tls_write(@session, byte) } if @session != 0

    @unsent << text
  end

  def step
    return if done?

    begin_session if @session == 0 && @connection.open? && Tls.ready?
    exchange if @session != 0
    lose(@connection.error) if !done? && @connection.failed?
  end

  # says goodbye and closes; what the server still sends is not read
  def close
    return if done?

    if @session != 0
      Tls.hw_tls_goodbye(@session)
      send_ciphertext
    end
    @connection.close
    end_session
    finish
  end

  def abort
    return if done?

    @connection.abort
    end_session
    give_up('given up')
  end

  def cancel = abort

  private

  def begin_session
    Tls.hw_tls_clock(UnixTime.of_hardware_clock)
    @session = Tls.hw_tls_open(@host)
    return lose('TLS could not be started') if @session == 0

    write(@unsent)
    @unsent = +''
  end

  # hands on what came and what is to go, both ways
  def exchange
    take_ciphertext
    @state = Tls.hw_tls_step(@session)
    send_ciphertext
    @about = Tls.hw_tls_about(@session) if @about.empty? && @state != Tls::HANDSHAKE
    while (byte = Tls.hw_tls_read(@session)) >= 0
      @received << byte.chr
    end
    return lose(Tls.hw_tls_error(@session)) if @state == Tls::FAILED

    @remote_finished = true if @state == Tls::ENDED || @connection.remote_finished?
  end

  def take_ciphertext
    @connection.received.each_byte { |byte| Tls.hw_tls_arrived(@session, byte) }
    @connection.received.clear
    Tls.hw_tls_server_closed(@session) if @connection.remote_finished?
  end

  def send_ciphertext
    text = +''
    while (byte = Tls.hw_tls_to_send(@session)) >= 0
      text << byte.chr
    end
    @connection.write(text) unless text.empty?
  end

  def lose(reason)
    @connection.close # after the alert that says why
    end_session
    give_up(reason)
  end

  def end_session
    Tls.hw_tls_free(@session) if @session != 0
    @session = 0
  end
end
