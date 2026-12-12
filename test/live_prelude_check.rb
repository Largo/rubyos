# Checks that what lib/live.rb tells the interpreter still matches the kernel:
#   ruby test/live_prelude_check.rb
# The interpreter's Live::App repeats lib/app.rb, and the constants of Theme
# and the fonts of Gfx are passed to it by name. A method or a constant added
# to the kernel and forgotten there would be missing in live apps only.
ROOT = File.expand_path('..', __dir__)
live = File.read(File.join(ROOT, 'lib/live.rb'))
app = File.read(File.join(ROOT, 'lib/app.rb'))
gfx = File.read(File.join(ROOT, 'lib/gfx.rb'))

def method_names(source) = source.scan(/^\s*def ([a-z_?=]+)/).flatten.uniq
def constant_names(module_body) = module_body.scan(/^  ([A-Z][A-Z0-9_]*)\s*=\s*(?:0x\h+|\d+)\s*(?:#.*)?$/).flatten
def module_body(source, name) = source[/^module #{name}\n.*?^end$/m] || ''
def told_names(live, table) = (live[/^  #{table} = \{.*?\}\.freeze/m] || '').scan(/'([A-Z0-9_]+)' =>/).flatten

live_app = live[/^      class App\n.*?^      end$/m]
problems = []
missing = method_names(app) - method_names(live_app) - %w[window]
problems << "Live::App lacks #{missing.join(', ')} of lib/app.rb" unless missing.empty?

{ 'Theme' => 'THEME', 'Gfx' => 'FONTS' }.each do |module_name, table|
  missing = constant_names(module_body(gfx, module_name)) - told_names(live, table)
  problems << "LivePrelude::#{table} lacks #{missing.join(', ')} of #{module_name}" unless missing.empty?
end

if problems.empty?
  puts 'ok: the live prelude matches lib/app.rb and lib/gfx.rb'
else
  puts problems
  exit 1
end
