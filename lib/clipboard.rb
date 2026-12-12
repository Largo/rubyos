# The clipboard of the whole system: one text, shared by every app
# (Code, Calculator, Terminal, the text fields of lib/ui.rb).
module Clipboard
  @text = +''
  @copies = 0

  def self.text = @text
  def self.empty? = @text.empty?

  # how many times an app has put a text here; HostLink passes each on to the host
  def self.copies = @copies

  def self.text=(text)
    @text = text
    @copies += 1
  end

  # a text that comes from the host's clipboard, which has it already
  def self.take_from_host(text)
    @text = text
  end
end
