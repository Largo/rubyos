# Calls from the compiled kernel into Fluxpinel (its kernel/fluxpinel.rb)
module Fluxpinel
  native_func :eval, [:string], :any, 'fx_api_eval'
  # call(object, method_name, arguments): arguments is an Array, or nil for none
  native_func :call, %i[any string any], :any, 'fx_api_call'
  native_func :session, [], :any, 'fx_api_session'
  native_func :feed, %i[any string], :string, 'fx_api_feed'

  STOPPED = 'stopped with Ctrl+C'.freeze

  # Interpreted, so that its raise lands in the interpreted program. kernel.c
  # delivers the timer as SIGALRM a few times a second, and the interpreter
  # runs the block between two steps of the program.
  STOP_TRAP = "trap('ALRM') { raise Interrupt, '#{STOPPED}' if RubyOS.sched.stop_requested? }".freeze

  # eval, but Ctrl+C stops the program: it raises Interrupt in the caller
  def self.run(source)
    RubyOS.sched.enter_interpreter
    Fluxpinel.eval(source)
  ensure
    RubyOS.sched.leave_interpreter
  end

  # feed, but Ctrl+C stops the line: the reply is then the Interrupt
  def self.run_line(session, line)
    RubyOS.sched.enter_interpreter
    Fluxpinel.feed(session, line)
  # The interpreter answers its own errors. This one it could not: in the
  # browser the stack that overflowed was the one it ran on (wasm/fiber_jspi.c).
  rescue SystemStackError => e
    "#{e.message} (SystemStackError)\n"
  ensure
    RubyOS.sched.leave_interpreter
  end

  def self.stopped?(reply) = reply.start_with?("#{STOPPED} (Interrupt)")
end
