# The live apps the user installed (`install FILE` in the Terminal): their
# files are listed in the file `installed-apps`, and they stand in the start
# menu and on the desktop after the compiled apps, also after a reboot.
module InstalledApps
  LIST_FILE = 'installed-apps'.freeze

  # the names of all apps: the compiled ones, then the installed ones
  def self.names
    refresh unless @names
    @names
  end

  # the files of the list that are still there
  def self.files = RubyOS.files.read(LIST_FILE).split("\n").select { |file| RubyOS.files.exist?(file) }

  # Reads the list again. Each file is evaluated once, for the title its app
  # has; a file that does not load is left out.
  def self.refresh
    @files = {}
    files.each do |file|
      app = load_app(file)
      @files[unused_name(app.title, file)] = file if app && !app.failed?
    end
    @names = Apps::NAMES + @files.keys
    @files.each_key { |name| RubyOS.forget_sample(name) }
  end

  # The name in the menu: the title up to a dash ("Scribble — 3 strokes" is
  # Scribble). One that an app before it has already gets the file's name added.
  def self.unused_name(title, file)
    name = title.split(' — ')[0].to_s.strip
    name = file if name.empty?
    Apps::NAMES.include?(name) || @files.key?(name) ? "#{name} (#{file})" : name
  end

  def self.installed?(file) = files.include?(file)

  # a new object of the app, compiled or installed; nil when there is none of that name
  def self.make(name)
    app = Apps.make(name)
    return app if app

    names
    @files.key?(name) ? load_app(@files[name]) : nil
  end

  # the LiveApp of a file; nil when the file is not a live app or does not load
  def self.load_app(file)
    source = RubyOS.files.read(file)
    return nil unless LiveCode.live?(source)

    LiveCode.build(source, file)
  rescue StandardError, ScriptError, SystemStackError, NoMemoryError, SystemExit, SignalException => e
    Serial.log "installed app #{file}: #{e.class}: #{e.message}"
    nil
  end

  # → what happened, for the Terminal
  def self.install(file)
    return "#{file}: no such file" unless RubyOS.files.exist?(file)
    return "#{file} is installed already" if installed?(file)

    app = load_app(file)
    return "#{file} is not a live app: it needs a class derived from App, or def draw(canvas, time)" unless app
    return "#{file} fails: #{app.failure}" if app.failed?

    write_list(files + [file])
    "Installed #{file}: it is in the start menu and on the desktop"
  end

  def self.uninstall(file)
    return "#{file} is not installed" unless installed?(file)

    write_list(files - [file])
    "Removed #{file} from the start menu; the file stays"
  end

  def self.write_list(list)
    RubyOS.files[LIST_FILE] = list.join("\n")
    refresh
    RubyOS.wm.damage_all
  end
end
