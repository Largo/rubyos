# The apps of the start menu and the desktop. To add one: require its file
# here, add its name to NAMES and a line to make.
require_relative 'terminal'
require_relative 'terminal_network'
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
require_relative 'notes'
require_relative 'gem_miner'
require_relative 'ruby_run'
require_relative 'weather_report'
require_relative 'weather_icon'
require_relative 'weather'
require_relative 'settings'
require_relative 'about'
require_relative 'tour'
require_relative 'tour_script'
require_relative 'tour_demo'
require_relative 'welcome'

module Apps
  # "System Monitor", not "Monitor": Spinel takes the bare name for Ruby's Monitor class
  NAMES = ['Terminal', 'Code', 'Files', 'Music', 'Calculator', 'System Monitor', 'Clock', 'Paint',
           'Notes', 'Gem Miner', 'Ruby Run', 'Weather', 'Settings', 'About', 'Welcome'].freeze

  # the apps with an icon on the desktop; Welcome is in the start menu only
  ON_DESKTOP = NAMES.reject { |name| name == 'Welcome' }.freeze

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
    when 'Notes' then Notes.new
    when 'Gem Miner' then GemMiner.new
    when 'Ruby Run' then RubyRun.new
    when 'Weather' then Weather.new
    when 'Settings' then Settings.new
    when 'About' then About.new
    when 'Welcome' then Welcome.new
    end
  end
end
