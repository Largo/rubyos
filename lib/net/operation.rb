# Something the network does that takes a while: getting an address, looking
# up a name, a ping, an HTTP request. Network#start takes one into its care
# and gives it a step on every poll. Whoever started it looks at done? from
# time to time (an app in its tick), then at failed? and error.
#
# messages are lines for the user, added as things happen: the Terminal
# prints them while the operation runs.
class NetOperation
  attr_reader :error, :messages

  def initialize(network)
    @network = network
    @done = false
    @error = ''
    @messages = []
  end

  def done? = @done
  def failed? = !@error.empty?

  # called on every poll until done?
  def step; end

  # the owner no longer wants it
  def cancel
    give_up('stopped') unless @done
  end

  private

  def finish
    @done = true
  end

  def give_up(reason)
    @error = reason
    @done = true
  end

  def say(line)
    @messages << line
  end

  def seconds_since(ticks) = (HW.hw_ticks - ticks) / 100
end
