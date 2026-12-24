# Tests of HTTPS, on the host's Ruby and compiler:
#   ruby test/tls_test.rb      (needs setup.sh run once, and cc)
# tls/ is compiled for the host, with the certificate of a test authority in
# place of tls/roots.pem. lib/net/tls.rb and lib/net/http.rb run as they are;
# only TCP is the host's, and the servers are OpenSSL's, on 127.0.0.1.
require 'minitest/autorun'
require 'fiddle'
require 'fileutils'
require 'openssl'
require 'socket'

ROOT = File.expand_path('..', __dir__)
BUILD = File.join(ROOT, 'build', 'tls-test')
FileUtils.mkdir_p(BUILD)

# makes certificates as an authority does
module TestCertificates
  module_function

  KEYS = {
    ec: OpenSSL::PKey::EC.generate('prime256v1'), rsa: OpenSSL::PKey::RSA.new(2048),
    authority: OpenSSL::PKey::EC.generate('secp384r1'), stranger: OpenSSL::PKey::EC.generate('prime256v1')
  }.freeze
  DAY = 86_400

  # the certificate the tests trust is kept, so that tls/ is not compiled again for every run
  def authority
    @authority ||= begin
      files = [File.join(BUILD, 'authority.pem'), File.join(BUILD, 'authority.key')]
      unless files.all? { |file| File.exist?(file) }
        certificate = make('Test Authority', KEYS[:authority], nil, KEYS[:authority], ca: true, days: 3650)
        File.write(files[0], certificate.to_pem)
        File.write(files[1], KEYS[:authority].to_pem)
      end
      [OpenSSL::X509::Certificate.new(File.read(files[0])), OpenSSL::PKey.read(File.read(files[1]))]
    end
  end

  def make(name, key, issuer, issuer_key, options = {})
    certificate = OpenSSL::X509::Certificate.new
    certificate.version = 2
    certificate.serial = rand(1..1_000_000_000)
    certificate.subject = OpenSSL::X509::Name.new([['CN', name]])
    certificate.issuer = issuer ? issuer.subject : certificate.subject
    certificate.public_key = key
    start = Time.now + ((options[:from] || -1) * DAY)
    certificate.not_before = start
    certificate.not_after = Time.now + ((options[:days] || 30) * DAY)
    extensions = OpenSSL::X509::ExtensionFactory.new(issuer || certificate, certificate)
    if options[:ca]
      certificate.add_extension(extensions.create_extension('basicConstraints', 'CA:TRUE', true))
      certificate.add_extension(extensions.create_extension('keyUsage', 'keyCertSign, cRLSign', true))
    else
      names = options[:names] || "DNS:#{name}"
      certificate.add_extension(extensions.create_extension('subjectAltName', names))
    end
    certificate.sign(issuer_key, OpenSSL::Digest.new(options[:digest] || 'SHA256'))
  end

  # [certificate, key] of a server, signed by the authority of the tests
  def server(name, kind = :ec, options = {})
    issuer, issuer_key = authority
    [make(name, KEYS[kind], issuer, issuer_key, options), KEYS[kind]]
  end
end

TestCertificates.authority
File.write(File.join(BUILD, 'moments.c'), <<~C)
  #include <stdint.h>
  #include <stdio.h>
  int moments = 256;
  int counted_moments(void) { return moments; }
  void take_moments(uint64_t words[16]) { FILE *f = fopen("/dev/urandom", "r"); fread(words, 8, 16, f); fclose(f); }
C
built = Dir.chdir(ROOT) do
  system('tls/build.sh', 'build/tls-test/tls.a', 'cc -fPIC', 'build/tls-test/authority.pem', out: File::NULL) &&
    system('cc -fPIC -shared -o build/tls-test/tls.so build/tls-test/moments.c ' \
           '-Wl,--whole-archive build/tls-test/tls.a -Wl,--no-whole-archive')
end
abort 'tls/ could not be compiled' unless built

# ffi_func, as Spinel has it, by Fiddle
module HostFfi
  LIBRARY = Fiddle.dlopen(File.join(BUILD, 'tls.so'))
  TYPES = { long: Fiddle::TYPE_LONG, str: Fiddle::TYPE_VOIDP, void: Fiddle::TYPE_VOID }.freeze

  def ffi_func(name, arguments, result)
    function = Fiddle::Function.new(LIBRARY[name.to_s], arguments.map { |type| TYPES[type] }, TYPES[result])
    define_singleton_method(name) do |*values|
      answer = function.call(*values)
      result == :str ? answer.to_s : answer
    end
  end
end
Module.include(HostFfi)

module HW
  def self.hw_ticks = (Process.clock_gettime(Process::CLOCK_MONOTONIC) * 100).to_i
end

module RubyOS
  VERSION = 'test'.freeze
end

module UnixTime
  @ahead = 0
  class << self
    attr_accessor :ahead
  end
  def self.of_hardware_clock = Time.now.to_i + @ahead
end

require_relative '../lib/net/operation'
require_relative '../lib/net/tls'
require_relative '../lib/net/http'

module IPv4
  NONE = 0
end

# in place of lib/net/dns.rb: every name is this computer
class DnsLookup < NetOperation
  def initialize(network, _name)
    super(network)
    @done = true
  end

  def address = 1
end

# in place of lib/net/tcp.rb: the same methods over a socket of the host
class TcpConnection
  attr_reader :received, :error

  def initialize(network, _local_port, _remote, port)
    @port = network.ports.fetch(port, port)
    @received = +''
    @error = ''
    @finished = false
  end

  def open
    @socket = TCPSocket.new('127.0.0.1', @port)
    self
  end

  def step
    loop { @received << @socket.read_nonblock(700) }
  rescue IO::WaitReadable
    nil
  rescue IOError, SystemCallError # (the end of the file is an IOError)
    @finished = true
  end

  def open? = true
  def failed? = false
  def cut_off? = false
  def about = ''
  def remote_finished? = @finished

  def write(text)
    @socket.write(text)
  rescue SystemCallError
    @finished = true
  end

  def close = @socket.close_write
  def abort = @socket.close
end

class HostNetwork
  attr_reader :ports

  def initialize(ports)
    @ports = ports # the port in the address => the port of the test's server
    @operations = []
    @connections = []
  end

  def start(operation)
    @operations << operation
    operation
  end

  def connect(address, port)
    @connections << TcpConnection.new(self, 0, address, port)
    @connections.last.open
  end

  def run(request)
    start(request)
    until request.done?
      @connections.each(&:step)
      @operations.each(&:step)
      @operations.reject!(&:done?)
      sleep 0.001
    end
    request
  end
end

class TlsTest < Minitest::Test
  NAME = 'server.test'.freeze
  PLAIN_ANSWER = "HTTP/1.0 200 OK\r\nContent-Length: 5\r\n\r\nhello".freeze

  def setup
    @servers = []
    UnixTime.ahead = 0
  end

  def teardown = @servers.each(&:kill)

  # a TLS server for one connection after the other; gives its port. rules: changes to the SSLContext.
  # The block gets the socket and the request, and answers.
  def serve(certificate = TestCertificates.server(NAME), rules = {}, &answer)
    context = OpenSSL::SSL::SSLContext.new
    context.cert, context.key = certificate
    context.servername_cb = proc { |_, name| (@asked_name = name) && nil }
    rules.each { |name, value| context.public_send("#{name}=", value) }
    listener = TCPServer.new('127.0.0.1', 0)
    @servers << Thread.new do
      loop { answer_one(listener.accept, context, answer) }
    end
    listener.addr[1]
  end

  def answer_one(tcp, context, answer)
    ssl = OpenSSL::SSL::SSLSocket.new(tcp, context)
    ssl.accept
    request = +''
    request << ssl.readpartial(4096) until request.include?("\r\n\r\n")
    @request = request
    answer ? answer.call(ssl, tcp) : ssl.write(PLAIN_ANSWER)
    ssl.close
  rescue OpenSSL::SSL::SSLError, SystemCallError, IOError => e
    @server_error = e
    tcp.close
  end

  def get(url, ports)
    network = HostNetwork.new(ports)
    network.run(HttpRequest.new(network, url))
  end

  def get_from(port, name = NAME) = get("https://#{name}/", { 443 => port })

  def assert_refused(reason, request)
    assert_predicate request, :failed?, 'the answer was taken'
    assert_includes request.error, reason
    assert_empty request.body
  end

  def test_newest_version
    request = get("https://#{NAME}/a?b=c", { 443 => serve })
    assert_equal '', request.error
    assert_equal [200, 'hello'], [request.status, request.body]
    assert_match(/\ATLSv1.3, TLS1-3-[A-Z0-9-]+, certificate from CN=Test Authority\z/, request.security)
    assert_equal NAME, @asked_name
    assert_includes @request, "GET /a?b=c HTTP/1.0\r\nHost: #{NAME}\r\n"
  end

  def test_older_version_with_each_cipher
    %w[ECDHE-RSA-AES128-GCM-SHA256 ECDHE-RSA-AES256-GCM-SHA384 ECDHE-RSA-CHACHA20-POLY1305].each do |cipher|
      port = serve(TestCertificates.server(NAME, :rsa), { max_version: OpenSSL::SSL::TLS1_2_VERSION, ciphers: cipher })
      request = get_from(port)
      assert_equal ['', 'hello'], [request.error, request.body], cipher
      assert_includes request.security, 'TLSv1.2'
    end
  end

  def test_each_curve
    %w[X25519 P-256 P-384 P-521].each do |curve|
      assert_equal 'hello', get_from(serve(TestCertificates.server(NAME), { ecdh_curves: curve })).body, curve
    end
  end

  def test_rsa_certificate
    assert_equal 'hello', get_from(serve(TestCertificates.server(NAME, :rsa))).body
  end

  # as on the web: the root signs an authority, and that one signs the server
  def test_authority_in_between
    root, root_key = TestCertificates.authority
    middle_key = TestCertificates::KEYS[:stranger]
    middle = TestCertificates.make('Middle', middle_key, root, root_key, ca: true)
    leaf = TestCertificates.make(NAME, TestCertificates::KEYS[:rsa], middle, middle_key)
    certificate = [leaf, TestCertificates::KEYS[:rsa]]
    assert_equal 'hello', get_from(serve(certificate, { extra_chain_cert: [middle] })).body
    assert_refused 'no authority that RubyOS trusts', get_from(serve(certificate)) # the server forgot to send it
  end

  def test_wildcard_and_address
    port = serve(TestCertificates.server(NAME, :ec, names: 'DNS:*.wild.test, IP:10.1.2.3'))
    assert_equal 'hello', get_from(port, 'a.wild.test').body
    assert_equal 'hello', get_from(port, '10.1.2.3').body
    assert_refused 'it is for another name', get_from(port, 'a.b.wild.test')
    assert_refused 'it is for another name', get_from(port, '10.1.2.4')
  end

  def test_big_answer
    body = Random.new(1).bytes(300_000)
    port = serve { |ssl, _| ssl.write("HTTP/1.0 200 OK\r\nContent-Length: #{body.bytesize}\r\n\r\n#{body}") }
    assert get_from(port).body.b == body, 'the answer arrived changed'
  end

  # ---- certificates that must not be taken ----

  def test_other_name = assert_refused('it is for another name', get_from(serve, 'other.test'))

  def test_expired
    port = serve(TestCertificates.server(NAME, :ec, from: -30, days: -1))
    assert_refused 'it has expired', get_from(port)
  end

  def test_not_valid_yet
    port = serve(TestCertificates.server(NAME, :ec, from: 5))
    assert_refused 'it is not valid yet', get_from(port)
  end

  def test_wrong_clock
    UnixTime.ahead = -20 * 365 * 86_400
    assert_refused "or this computer's clock is wrong", get_from(serve)
  end

  def test_unknown_authority
    key = TestCertificates::KEYS[:stranger]
    stranger = TestCertificates.make('Test Authority', key, nil, key, ca: true)
    forged = TestCertificates.make(NAME, TestCertificates::KEYS[:ec], stranger, key)
    assert_refused 'no authority that RubyOS trusts', get_from(serve([forged, TestCertificates::KEYS[:ec]]))
  end

  def test_signed_by_itself
    key = TestCertificates::KEYS[:ec]
    assert_refused 'no authority that RubyOS trusts', get_from(serve([TestCertificates.make(NAME, key, nil, key), key]))
  end

  def test_signature_with_an_old_hash
    port = serve(TestCertificates.server(NAME, :ec, digest: 'SHA1'), { security_level: 0 })
    assert_refused 'no longer safe', get_from(port)
  end

  # a server's certificate is not an authority: what it signs counts for nothing
  def test_signed_by_a_server
    middle, middle_key = TestCertificates.server(NAME)
    leaf = TestCertificates.make('victim.test', TestCertificates::KEYS[:rsa], middle, middle_key)
    port = serve([leaf, TestCertificates::KEYS[:rsa]], { extra_chain_cert: [middle] })
    assert_refused 'the server\'s certificate is not good', get_from(port, 'victim.test')
  end

  # ---- attacks and old servers ----

  def test_old_version_is_refused
    port = serve(TestCertificates.server(NAME, :rsa),
                 { min_version: OpenSSL::SSL::TLS1_VERSION, max_version: OpenSSL::SSL::TLS1_1_VERSION,
                   security_level: 0, ciphers: 'ALL:@SECLEVEL=0' })
    assert_refused 'the TLS handshake failed', get_from(port)
  end

  def test_answer_changed_on_the_way
    port = serve
    proxy = relay(port) { |bytes, count| count > 2500 ? bytes.tap { bytes.setbyte(-1, bytes.getbyte(-1) ^ 1) } : bytes }
    assert_predicate get_from(proxy), :failed?
  end

  # hands bytes on both ways; the block may change what the server says (and knows how much it was so far)
  def relay(port, &change)
    listener = TCPServer.new('127.0.0.1', 0)
    @servers << Thread.new do
      client = listener.accept
      server = TCPSocket.new('127.0.0.1', port)
      Thread.new { IO.copy_stream(client, server) rescue nil } # rubocop:disable Style/RescueModifier
      count = 0
      loop do
        bytes = server.readpartial(100_000)
        count += bytes.bytesize
        client.write(count > 500 ? change.call(bytes, 9999) : bytes)
      end
    rescue EOFError, SystemCallError
      client&.close
    end
    listener.addr[1]
  end

  def test_answer_cut_off
    answers = { 'Content-Length: 50' => 'hello', 'X: y' => 'hello', 'Transfer-Encoding: chunked' => "5\r\nhello\r\n" }
    answers.each do |header, body|
      port = serve { |ssl, tcp| cut(ssl, tcp, "HTTP/1.1 200 OK\r\n#{header}\r\n\r\n#{body}") }
      request = get_from(port)
      assert_includes request.error, 'cut off', header
    end
  end

  # the TCP connection ends without the goodbye of TLS
  def cut(ssl, tcp, text)
    ssl.write(text)
    ssl.flush
    tcp.close
  end

  def test_answer_that_says_where_it_ends_needs_no_goodbye
    [['Content-Length: 5', 'hello'], ['Transfer-Encoding: chunked', "5\r\nhello\r\n0\r\n\r\n"]].each do |header, body|
      port = serve { |ssl, tcp| cut(ssl, tcp, "HTTP/1.1 200 OK\r\n#{header}\r\n\r\n#{body}") }
      assert_equal ['', 'hello'], [get_from(port).error, get_from(port).body], header
    end
  end

  def test_not_a_tls_server
    listener = TCPServer.new('127.0.0.1', 0)
    @servers << Thread.new do
      client = listener.accept
      client.readpartial(4096)
      client.write("HTTP/1.0 400 Bad Request\r\n\r\n")
      client.close
    end
    assert_refused 'the TLS handshake failed', get_from(listener.addr[1])
  end

  # ---- redirects ----

  def test_redirects
    target = serve
    port = serve { |ssl, _| ssl.write("HTTP/1.0 302 Found\r\nLocation: https://#{NAME}:8443/there\r\n\r\n") }
    request = get("https://#{NAME}/", { 443 => port, 8443 => target })
    assert_equal ['', 'hello'], [request.error, request.body]
    assert_includes @request, "GET /there HTTP/1.0\r\nHost: #{NAME}:8443\r\n"
  end

  def test_redirect_from_http_to_https
    plain = TCPServer.new('127.0.0.1', 0)
    @servers << Thread.new do
      client = plain.accept
      client.readpartial(4096)
      client.write("HTTP/1.0 301 Moved\r\nLocation: https://#{NAME}/\r\n\r\n")
      client.close
    end
    request = get("http://#{NAME}/", { 80 => plain.addr[1], 443 => serve })
    assert_equal ['', 'hello', "https://#{NAME}/"], [request.error, request.body, request.url]
  end

  def test_no_redirect_to_plain_http
    port = serve { |ssl, _| ssl.write("HTTP/1.0 302 Found\r\nLocation: http://#{NAME}/\r\n\r\n") }
    assert_refused 'redirects to an address without HTTPS', get_from(port)
  end

  # ---- the roots ----

  def test_roots
    pem = File.read(File.join(ROOT, 'tls', 'roots.pem'), encoding: 'UTF-8')
    roots = pem.scan(/-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----/m)
    roots = roots.map { |text| OpenSSL::X509::Certificate.new(text) }
    assert_operator roots.size, :>, 100
    roots.each { |root| assert_equal root.issuer.to_s, root.subject.to_s }
    assert_equal roots.size, roots.map(&:to_der).uniq.size
  end
end
