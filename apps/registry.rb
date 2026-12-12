# The apps of the start menu and the desktop. To add one: require its file
# here, add its name to NAMES and a line to make.
require_relative 'terminal'
require_relative 'files'
require_relative 'calculator'

module Apps
  NAMES = %w[Terminal Files Calculator].freeze

  def self.make(name)
    case name
    when 'Terminal' then Terminal.new
    when 'Files' then Files.new
    when 'Calculator' then Calculator.new
    end
  end
end
