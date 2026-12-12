# The apps of the start menu and the desktop. To add one: require its file
# here, add its name to NAMES and a line to make.
require_relative 'terminal'
require_relative 'text_buffer'
require_relative 'ruby_highlighter'
require_relative 'output_log'
require_relative 'code'

module Apps
  NAMES = %w[Terminal Code].freeze

  def self.make(name)
    case name
    when 'Terminal' then Terminal.new
    when 'Code' then Code.new
    end
  end
end
