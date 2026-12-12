# The apps of the start menu and the desktop. To add one: require its file
# here, add its name to NAMES and a line to make.
require_relative 'terminal'
require_relative 'system_monitor'
require_relative 'clock'
require_relative 'paint'

module Apps
  # "System Monitor", not "Monitor": Spinel takes the bare name for Ruby's Monitor class
  NAMES = ['Terminal', 'System Monitor', 'Clock', 'Paint'].freeze

  def self.make(name)
    case name
    when 'Terminal' then Terminal.new
    when 'System Monitor' then SystemMonitor.new
    when 'Clock' then ClockApp.new
    when 'Paint' then Paint.new
    end
  end
end
