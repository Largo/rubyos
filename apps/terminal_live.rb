# The Terminal's commands for live apps (lib/live.rb): `run` opens one in a
# window, `install` puts it into the start menu.
class Terminal
  def ran_live?(command, args)
    case command
    when 'install' then puts_line(InstalledApps.install(args[0].to_s))
    when 'uninstall' then puts_line(InstalledApps.uninstall(args[0].to_s))
    when 'examples' then puts_line(LiveExamples.restore)
    else return false
    end
    true
  end

  # `run FILE` on a live app: its window, or why there is none
  def open_live(name, source)
    app = LiveCode.build(source, name)
    return puts_line("#{app.failure_place}: #{app.failure}", Theme::YELLOW) if app.failed?

    RubyOS.wm.open(app)
    puts_line("opened #{app.title} in a window", Theme::DIM)
  end
end
