# Fetches a web address with HTTP or HTTPS: looks up the host, opens a TCP
# connection, for https with TLS over it (lib/net/tls.rb), sends the request,
# and reads until the server closes.
#
#   request = RubyOS.net.start(HttpRequest.new(RubyOS.net, 'https://wttr.in/Tokyo?format=3'))
#   ... later, when request.done? and not request.failed?:
#   request.status   # 200
#   request.body     # "Tokyo: +7°C"
class HttpRequest < NetOperation
  PLAIN = 'http://'.freeze
  SECURE = 'https://'.freeze
  PLAIN_PORT = 80
  SECURE_PORT = 443
  PATIENCE_TICKS = 2000
  LONGEST_ANSWER = 1_048_576
  REDIRECTS = [301, 302, 303, 307, 308].freeze
  MOST_REDIRECTS = 4
  HEADERS_END = "\r\n\r\n".freeze

  # status: the number in the answer's first line. headers: names in lower case.
  # security: for https, TLS version, cipher and who signed the certificate ('' in the browser, which has them)
  attr_reader :status, :headers, :body, :url, :security

  def initialize(network, url)
    super(network)
    @status = 0
    @headers = {}
    @body = +''
    @redirects = 0
    @started_at = HW.hw_ticks
    @host = +''
    @port = PLAIN_PORT
    @secure = false
    @security = ''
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
    @secure = url.start_with?(SECURE)
    return give_up("not a web address: #{url}") unless @secure || url.start_with?(PLAIN)

    rest = url[scheme.size, url.size]
    slash = rest.index('/') || rest.size
    host_and_port = rest[0, slash].split(':')
    return give_up("no host in #{url}") if host_and_port.empty? || host_and_port[0].empty?

    @host = host_and_port[0]
    @port = host_and_port.size > 1 ? host_and_port[1].to_i : usual_port
    @path = slash < rest.size ? rest[slash, rest.size] : '/'
    @connecting = false
    @lookup = @network.start(DnsLookup.new(@network, @host))
  end

  def scheme = @secure ? SECURE : PLAIN
  def usual_port = @secure ? SECURE_PORT : PLAIN_PORT

  # the host as the Host header and an address have it
  def host_and_port = @port == usual_port ? @host : "#{@host}:#{@port}"

  def connect
    @connecting = true
    connection = @network.connect(@lookup.address, @port)
    @connection = over_tls? ? @network.start(TlsConnection.new(@network, @host, connection)) : connection
    @connection.write("GET #{@path} HTTP/1.0\r\nHost: #{host_and_port}\r\nUser-Agent: RubyOS/#{RubyOS::VERSION}\r\n" \
                      "Accept: */*\r\nConnection: close\r\n\r\n")
  end

  # In the browser there is no TLS in RubyOS: the request goes to port 443 of
  # the page as it is, and the page makes the HTTPS connection (web/net.js).
  def over_tls? = @secure && Tls.here?

  def take_answer
    answer = @connection.received
    cut_off = @connection.cut_off?
    @security = @connection.about
    @connection.close
    split = answer.index(HEADERS_END)
    return give_up('the server sent no HTTP answer') if split.nil? || !answer.start_with?('HTTP/')

    lines = answer[0, split].split("\r\n")
    @status = lines[0].split[1].to_i
    @headers = {}
    lines.drop(1).each { |line| take_header(line) }
    @body = answer[split + HEADERS_END.size, answer.size]
    return follow(@headers['location']) if REDIRECTS.include?(@status) && @headers.key?('location')

    whole = whole?
    @body = unchunked(@body) if chunked?
    @body = @body.force_encoding('UTF-8') # the bytes came one at a time
    return give_up('the connection was cut off before the end of the answer') if cut_off && !whole

    finish
  end

  def chunked? = @headers.fetch('transfer-encoding', '').downcase.include?('chunked')

  # Does the answer itself say that it ends here? Many servers close without
  # the goodbye of TLS; then this has to tell whether something is missing.
  def whole?
    return last_chunk?(@body) if chunked?

    @headers.key?('content-length') && @body.bytesize >= @headers['content-length'].to_i
  end

  def take_header(line)
    colon = line.index(':')
    @headers[line[0, colon].downcase] = line[colon + 1, line.size].strip unless colon.nil?
  end

  def follow(location)
    @redirects += 1
    return give_up('too many redirects') if @redirects > MOST_REDIRECTS

    target = absolute(location)
    # whoever asked for https counts on nobody reading or changing the answer
    return give_up("#{@host} redirects to an address without HTTPS: #{target}") if @secure && target.start_with?(PLAIN)

    go_to(target)
  end

  # where a redirect points: it may leave out the scheme, or the host too
  def absolute(location)
    return "#{scheme}#{location[2, location.size]}" if location.start_with?('//')
    return "#{scheme}#{host_and_port}#{location}" if location.start_with?('/')

    location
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

  # does a chunked body reach the piece of length 0?
  def last_chunk?(chunked)
    at = 0
    line_end = chunked.index("\r\n", at)
    until line_end.nil?
      size = chunked[at, line_end - at]
      return size.start_with?('0') if size.to_i(16) == 0

      at = line_end + 2 + size.to_i(16) + 2
      line_end = at < chunked.size ? chunked.index("\r\n", at) : nil
    end
    false
  end
end
