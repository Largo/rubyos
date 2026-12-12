# The clipboard of the whole system: one text, shared by every app
# (Code, Calculator, Terminal, the text fields of lib/ui.rb).
module Clipboard
  @text = +''

  def self.text = @text
  def self.empty? = @text.empty?

  def self.text=(text)
    @text = text
  end
end
