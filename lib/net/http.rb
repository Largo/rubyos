# Fetches a web address with HTTP: looks up the host, opens a TCP connection,
# sends the request, and reads until the server closes. Plain HTTP only:
# RubyOS has no TLS, so an https address, or a redirect to one, is an error.
#
#   request = RubyOS.net.start(HttpRequest.new(RubyOS.net, 'http://wttr.in/Tokyo?format=3'))
#   ... later, when request.done? and not request.failed?:
#   request.status   # 200
#   request.body     # "Tokyo: +7°C"
class HttpRequest < NetOperation
  SCHEME = 'http://'.freeze
  DEFAULT_PORT = 80
  PATIENCE_TICKS = 2000
  LONGEST_ANSWER = 1_048_576
  REDIRECTS = [301, 302, 303, 307, 308].freeze
  MOST_REDIRECTS = 4
  HEADERS_END = "\r\n\r\n".freeze

  # status: the number in the answer's first line. headers: names in lower case.
  attr_reader :status, :headers, :body, :url

  def initialize(network, url)
    super(network)
    @status = 0
    @headers = {}
    @body = +''
    @redirects = 0
    @started_at = HW.hw_ticks
    @host = +''
    @port = DEFAULT_PORT
    @path = +'/'
    @lookup = DnsLookup.new(network, 'localhost') # replaced by go_to
    @connection = TcpConnection.new(network, 0, IPv4::NONE, 0) # the same
    @connecting = false
    @url = url
    go_to(url)
  end

  def step
    return if done?
    return stop('the server took too long') if HW.hw_ticks - @started_at > PATIENCE_TICKS
    return unless @lookup.done?
    return stop(@lookup.error) if @lookup.failed?

    connect unless @connecting
    return stop("#{@host}: #{@connection.error}") if @connection.failed?
    return stop('the answer is too long') if @connection.received.bytesize > LONGEST_ANSWER

    take_answer if @connection.remote_finished?
  end

  def cancel
    @lookup.cancel
    @connection.abort if @connecting
    super
  end

  private

  def stop(reason)
    @connection.abort if @connecting
    give_up(reason)
  end

  # starts over at another address: the first one, or where a redirect points
  def go_to(url)
    @url = url
    return give_up('RubyOS speaks HTTP but not HTTPS (it has no TLS)') if url.start_with?('https://')
    return give_up("not a web address: #{url}") unless url.start_with?(SCHEME)

    rest = url[SCHEME.size, url.size]
    slash = rest.index('/') || rest.size
    host_and_port = rest[0, slash].split(':')
    return give_up("no host in #{url}") if host_and_port.empty? || host_and_port[0].empty?

    @host = host_and_port[0]
    @port = host_and_port.size > 1 ? host_and_port[1].to_i : DEFAULT_PORT
    @path = slash < rest.size ? rest[slash, rest.size] : '/'
    @connecting = false
    @lookup = @network.start(DnsLookup.new(@network, @host))
  end

  def connect
    @connecting = true
    @connection = @network.connect(@lookup.address, @port)
    @connection.write("GET #{@path} HTTP/1.0\r\nHost: #{@host}\r\nUser-Agent: RubyOS/#{RubyOS::VERSION}\r\n" \
                      "Accept: */*\r\nConnection: close\r\n\r\n")
  end

  def take_answer
    answer = @connection.received
    @connection.close
    split = answer.index(HEADERS_END)
    return give_up('the server sent no HTTP answer') if split.nil? || !answer.start_with?('HTTP/')

    lines = answer[0, split].split("\r\n")
    @status = lines[0].split[1].to_i
    @headers = {}
    lines.drop(1).each { |line| take_header(line) }
    @body = answer[split + HEADERS_END.size, answer.size]
    @body = unchunked(@body) if @headers.fetch('transfer-encoding', '').downcase.include?('chunked')
    @body = @body.force_encoding('UTF-8') # the bytes came one at a time
    REDIRECTS.include?(@status) && @headers.key?('location') ? follow(@headers['location']) : finish
  end

  def take_header(line)
    colon = line.index(':')
    @headers[line[0, colon].downcase] = line[colon + 1, line.size].strip unless colon.nil?
  end

  def follow(location)
    @redirects += 1
    return give_up('too many redirects') if @redirects > MOST_REDIRECTS

    go_to(location.start_with?('/') ? "#{SCHEME}#{@host}#{location}" : location)
  end

  # A chunked body comes in pieces, each after a line with its length in
  # hexadecimal; a piece of length 0 ends it.
  def unchunked(chunked)
    whole = +''
    at = 0
    while at < chunked.size
      line_end = chunked.index("\r\n", at)
      break if line_end.nil?

      length = chunked[at, line_end - at].to_i(16)
      break if length == 0

      whole << chunked[line_end + 2, length]
      at = line_end + 2 + length + 2
    end
    whole
  end
end
