# The apps of the start menu and the desktop. To add one: require its file
# here, add its name to NAMES and a line to make.
require_relative 'terminal'
require_relative 'text_buffer'
require_relative 'ruby_highlighter'
require_relative 'output_log'
require_relative 'code'
require_relative 'music'
require_relative 'files'
require_relative 'calculator'
require_relative 'system_monitor'
require_relative 'clock'
require_relative 'paint'

module Apps
  # "System Monitor", not "Monitor": Spinel takes the bare name for Ruby's Monitor class
  NAMES = ['Terminal', 'Code', 'Files', 'Music', 'Calculator', 'System Monitor', 'Clock', 'Paint'].freeze

  def self.make(name)
    case name
    when 'Terminal' then Terminal.new
    when 'Code' then Code.new
    when 'Files' then Files.new
    when 'Music' then Music.new
    when 'Calculator' then Calculator.new
    when 'System Monitor' then SystemMonitor.new
    when 'Clock' then ClockApp.new
    when 'Paint' then Paint.new
    end
  end
end
