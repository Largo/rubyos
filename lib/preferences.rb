# What the user chose in Settings. It is kept in the file "settings", one
# "key=value" per line, and applied when the system starts.
module Preferences
  FILE = 'settings'.freeze
  ACCENT_NAMES = %w[Ruby Violet Blue Teal Green Amber].freeze
  ACCENT_COLORS = [Theme::ACCENT, 0xFF7C5CFF, 0xFF3B82F6, 0xFF14B8A6, 0xFF2FB56A, 0xFFF59E0B].freeze
  OFFSET_STEP = 30 # minutes: some time zones are half an hour off

  @accent = 0
  @welcome = true

  # the index of the accent color in ACCENT_COLORS
  def self.accent = @accent

  def self.accent=(index)
    @accent = index.clamp(0, ACCENT_COLORS.size - 1)
    Theme.accent = ACCENT_COLORS[@accent]
    RubyOS.wm.accent_changed
  end

  # does the Welcome window open when the system starts (apps/welcome.rb)
  def self.welcome = @welcome

  def self.welcome=(shown)
    @welcome = shown
  end

  # reads the file, if there is one, and applies every line of it
  def self.load
    return unless RubyOS.files.exist?(FILE)

    RubyOS.files.read(FILE).split("\n").each do |line|
      parts = line.strip.split('=', 2)
      apply(parts[0], parts[1]) if parts.size == 2
    end
  end

  def self.apply(key, value)
    case key
    when 'wallpaper' then Wallpapers.choose(value) unless value == Wallpapers.current
    when 'accent' then self.accent = [ACCENT_NAMES.index(value) || 0, 0].max
    when 'clock' then Clock.twelve_hour = value == '12'
    when 'seconds' then Clock.show_seconds = value == 'yes'
    when 'utc_offset' then Clock.offset = value.to_i
    when 'welcome' then @welcome = value != 'no'
    end
  end

  def self.save
    RubyOS.files[FILE] = "wallpaper=#{Wallpapers.current}\n" \
                         "accent=#{ACCENT_NAMES[@accent]}\n" \
                         "clock=#{Clock.twelve_hour ? '12' : '24'}\n" \
                         "seconds=#{Clock.show_seconds ? 'yes' : 'no'}\n" \
                         "utc_offset=#{Clock.offset}\n" \
                         "welcome=#{@welcome ? 'yes' : 'no'}\n"
  end
end
