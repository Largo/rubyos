# Tests of share links (apps/share_link.rb, lib/base64url.rb) on the host's Ruby:
#   ruby test/share_link_test.rb
# The desktop, the files and Code are stand-ins that note what was asked of them.
require 'minitest/autorun'
require 'base64'

module Serial
  def self.log(_text) = nil
end

module Clipboard
  class << self
    attr_accessor :text
  end
end

class HostLink
  COPIED_BYTES = 16 * 1024
end

module Apps
  NAMES = ['Terminal', 'Code', 'System Monitor', 'Gem Miner'].freeze
end

# what Code is asked to show
class Code
  class << self
    attr_accessor :shown
  end

  def open_shared(name, text)
    Code.shown << [name, text]
  end
end

module RubyOS
  Desktop = Struct.new(:toasts, :opened) do
    def notify(text) = toasts << text
    def open(app) = opened << app
  end

  class << self
    attr_accessor :wm, :files, :launched, :files_opened
  end

  def self.launch(name) = launched << name
  def self.open_file(app, name) = files_opened << [app, name]

  # the files as FileStore has them, counting the writes
  class Files
    attr_reader :writes

    def initialize(files)
      @files = files
      @writes = 0
    end

    def exist?(name) = @files.key?(name)
    def read(name) = @files[name] || ''

    def []=(name, text)
      @writes += 1
      @files[name] = text
    end
  end
end

require_relative '../apps/share_link'

class ShareLinkTest < Minitest::Test
  PAGE = 'https://example.org/rubyos/'.freeze
  PROGRAM = "puts 'Grüße ✓ 日本語 🙂'\n3.times { |i| puts i }\n".freeze

  def setup
    RubyOS.wm = RubyOS::Desktop.new([], [])
    RubyOS.files = RubyOS::Files.new('hello.rb' => "puts 1\n", 'kept.rb' => PROGRAM.dup)
    RubyOS.launched = []
    RubyOS.files_opened = []
    Code.shown = []
    Clipboard.text = +''
    ShareLink.instance_variable_set(:@arrivals, 0)
    ShareLink.instance_variable_set(:@page, +'')
  end

  # the page's side of the channel: six bytes an event, then the end
  def arrive(address)
    ShareLink.receive(0, 0)
    address.bytes.each_slice(6) do |piece|
      six = (piece + ([0] * 6)).first(6).inject(0) { |sum, byte| (sum << 8) | byte }
      ShareLink.receive(piece.size, six)
    end
    ShareLink.receive(ShareLink::FINISHED, 0)
    assert_predicate ShareLink, :pending?
    ShareLink.arrive
    refute_predicate ShareLink, :pending?
  end

  def test_base64_agrees_with_rubys
    ['', 'a', 'ab', 'abc', 'abcd', PROGRAM, (0..255).map(&:chr).join.b].each do |bytes|
      encoded = Base64Url.encode(bytes)
      assert_equal Base64.urlsafe_encode64(bytes, padding: false), encoded
      assert Base64Url.valid?(encoded)
      assert_equal bytes.b, Base64Url.decode(encoded).b
      assert_equal bytes.b, Base64Url.decode(Base64.strict_encode64(bytes)).b # + / and padding
    end
  end

  def test_base64_refuses_what_is_no_base64
    refute Base64Url.valid?('cHV0cyAx!')
    refute Base64Url.valid?('cHV0c') # five characters: one left over
    assert Base64Url.valid?('cHV0cw==')
  end

  def test_a_program_opens_unsaved_and_is_not_run
    arrive("#{PAGE}#code=#{Base64Url.encode(PROGRAM)}&name=greet.rb")
    assert_equal [['greet.rb', PROGRAM]], Code.shown
    assert_equal Encoding::UTF_8, Code.shown[0][1].encoding
    assert_equal 0, RubyOS.files.writes
    assert_match(/not been run/, RubyOS.wm.toasts.last)
  end

  def test_an_existing_file_is_never_replaced
    arrive("#{PAGE}?disk=x#name=hello.rb&code=#{Base64Url.encode(PROGRAM)}")
    assert_equal [['hello2.rb', PROGRAM]], Code.shown
    assert_equal "puts 1\n", RubyOS.files.read('hello.rb')
    assert_equal 0, RubyOS.files.writes
  end

  def test_the_same_program_as_the_file_opens_the_file
    arrive("#{PAGE}#code=#{Base64Url.encode(PROGRAM)}&name=kept.rb")
    assert_equal [%w[Code kept.rb]], RubyOS.files_opened
    assert_empty Code.shown
  end

  def test_names_are_reduced_to_plain_ones
    assert_equal 'etcpasswd', ShareLink.file_name('../../etc/passwd')
    assert_equal 'a-b_c.rb', ShareLink.file_name('.a-b_c.rb')
    assert_equal 'shared.rb', ShareLink.file_name('')
    assert_equal 'shared.rb', ShareLink.file_name('日本')
    assert_equal 40, ShareLink.file_name('x' * 100).length
    arrive("#{PAGE}#code=#{Base64Url.encode(PROGRAM)}")
    assert_equal 'shared.rb', Code.shown[0][0]
  end

  def test_plain_base64_percent_escapes_and_line_ends
    encoded = Base64.strict_encode64("a\r\nb\rc\td\0e").gsub('=', '%3D')
    arrive("#{PAGE}#code=#{encoded}")
    assert_equal "a\nb\nc  de", Code.shown[0][1]
  end

  def test_what_cannot_be_read_is_refused
    ['!!!!', Base64Url.encode("\xFF\xFEnot text".b), Base64Url.encode("cut \xE6\x97".b), 'A'].each do |code|
      arrive("#{PAGE}#code=#{code}")
      assert_match(/could not be read/, RubyOS.wm.toasts.last)
    end
    assert_empty Code.shown
  end

  def test_an_address_too_long_is_refused
    arrive("#{PAGE}#code=#{'A' * (ShareLink::ADDRESS_BYTES + 100)}")
    assert_match(/too long/, RubyOS.wm.toasts.last)
    assert_empty Code.shown
  end

  def test_app_opens_once
    arrive("#{PAGE}?app=system-monitor")
    assert_equal ['System Monitor'], RubyOS.launched
    arrive("#{PAGE}?app=system-monitor#code=#{Base64Url.encode(PROGRAM)}") # the fragment changed
    assert_equal ['System Monitor'], RubyOS.launched
    assert_equal 1, Code.shown.size
  end

  def test_other_spellings_of_an_app_and_unknown_ones
    arrive("#{PAGE}?disk=new&app=Gem%20Miner")
    assert_equal ['Gem Miner'], RubyOS.launched
    setup
    arrive("#{PAGE}#app=Solitaire")
    assert_empty RubyOS.launched
    assert_match(/does not have/, RubyOS.wm.toasts.last)
  end

  def test_share_builds_a_link_that_opens_the_same_program
    assert_equal ShareLink::NOT_IN_A_BROWSER, ShareLink.copy('greet.rb', PROGRAM)
    assert_empty Clipboard.text

    arrive("#{PAGE}index.html?disk=x#code=#{Base64Url.encode('old')}")
    Code.shown.clear
    assert_match(/copied/, ShareLink.copy('greet.rb', PROGRAM))
    assert_equal "#{PAGE}index.html#code=#{Base64.urlsafe_encode64(PROGRAM, padding: false)}&name=greet.rb",
                 Clipboard.text
    assert_predicate Clipboard.text, :ascii_only?
    arrive(Clipboard.text)
    assert_equal [['greet.rb', PROGRAM]], Code.shown
  end

  def test_share_refuses_what_the_copy_channel_cannot_carry
    arrive(PAGE)
    assert_match(/Nothing to share/, ShareLink.copy('empty.rb', ''))
    assert_match(/Too long to share/, ShareLink.copy('big.rb', 'x' * 13_000))
    assert_empty Clipboard.text
    assert_match(/copied/, ShareLink.copy('fits.rb', 'x' * 12_000))
  end
end
