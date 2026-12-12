# The apps of the start menu and the desktop. To add one: require its file
# here, add its name to NAMES and a line to make.
require_relative 'terminal'

module Apps
  NAMES = %w[Terminal Music].freeze

  def self.make(name)
    case name
    when 'Terminal' then Terminal.new
    when 'Music' then Music.new
    end
  end
end
