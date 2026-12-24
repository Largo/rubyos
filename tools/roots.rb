# The root certificates RubyOS trusts (tls/roots.pem), for the kernel and for people:
#   ruby tools/roots.rb tls/roots.pem OUT.c    the certificates as a C file (tls/build.sh does this)
#   ruby tools/roots.rb --collect DIR > tls/roots.pem
#       a new list, from a directory of .crt files. Debian and Ubuntu keep
#       Mozilla's in /usr/share/ca-certificates/mozilla (package ca-certificates)
module Roots
  BLOCK = /-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----/m
  BYTES_PER_LINE = 24

  # each certificate in binary (DER)
  def self.read(pem) = pem.scan(BLOCK).map { |(text)| text.unpack1('m') }

  # the files of a directory as one, each under its name
  def self.collect(directory)
    Dir[File.join(directory, '*.crt')].map do |file|
      "# #{File.basename(file, '.crt')}\n#{File.read(file).strip}\n"
    end
  end

  # one array with all of them, and how long each is (tls/tls.c reads both)
  def self.to_c(certificates)
    lines = certificates.join.bytes.each_slice(BYTES_PER_LINE).map { |bytes| "#{bytes.join(',')}," }
    <<~C
      /* made by tools/roots.rb: the root certificates, one after the other */
      const unsigned char tls_roots[] = {
      #{lines.join("\n")}
      };
      const unsigned int tls_root_sizes[] = { #{certificates.map(&:bytesize).join(', ')} };
      const unsigned int tls_root_count = #{certificates.size};
    C
  end
end

if ARGV[0] == '--collect'
  puts '# The root certificates RubyOS trusts for HTTPS: those Mozilla ships in Firefox (Mozilla Public License 2.0),'
  puts '# as the Linux package ca-certificates has them. Made by tools/roots.rb --collect; see docs/HTTPS.md.'
  puts Roots.collect(ARGV[1])
else
  certificates = Roots.read(File.read(ARGV[0], encoding: 'UTF-8'))
  abort "#{ARGV[0]}: no certificates" if certificates.empty?
  File.write(ARGV[1], Roots.to_c(certificates))
  puts "#{certificates.size} root certificates, #{certificates.sum(&:bytesize)} bytes"
end
