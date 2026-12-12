# The wallpapers Settings offers, and the task that paints one while the
# desktop keeps running. Aurora (lib/wallpaper.rb) is painted at boot and
# kept; the others are in lib/wallpapers/.
require_relative 'dice'
require_relative 'wallpapers/design'
require_relative 'wallpapers/sunset_peaks'
require_relative 'wallpapers/deep_sea'
require_relative 'wallpapers/honeycomb'
require_relative 'wallpapers/twilight'

# Paints one design in steps of a few milliseconds: the rows at the design's
# reduced size, then the scaling up in bands, then the sharp details.
class WallpaperJob
  SLICE_TICKS = 2 # how long one step may paint, in 10 ms ticks
  BAND_ROWS = 24 # screen rows scaled up at a time

  attr_reader :canvas

  def initialize(design, width, height)
    @design = design
    @canvas = Canvas.new(width, height)
    divisor = design.divisor
    @small = divisor == 1 ? @canvas : Canvas.new(width / divisor, height / divisor)
    @design.prepare(@small.w, @small.h)
    @next_row = 0
    @next_band = divisor == 1 ? height : 0
    @detailed = false
    @started = Port.ticks
  end

  # since the job was made, in milliseconds
  def age_ms = (Port.ticks - @started) * 10

  def name = @design.name
  def done? = @detailed

  # how far the painting is, 0 to 100
  def percent
    rows_share = @small.equal?(@canvas) ? 95 : 60
    scale_share = 95 - rows_share
    (@next_row * rows_share / @small.h) + (@next_band * scale_share / @canvas.h) + (@detailed ? 5 : 0)
  end

  # paints for one time slice
  def step
    started = Port.ticks
    paint_next while !done? && Port.ticks - started < SLICE_TICKS
  end

  def paint_next
    if @next_row < @small.h
      @design.paint_row(@small, @next_row)
      @next_row += 1
    elsif @next_band < @canvas.h
      scale_band
    else
      @design.paint_details(@canvas)
      @detailed = true
    end
  end

  def scale_band
    @canvas.clip(0, @next_band, @canvas.w, BAND_ROWS)
    @canvas.scale(@small, 0, 0, @canvas.w, @canvas.h)
    @canvas.noclip
    @next_band += BAND_ROWS
  end

  # the whole picture at once: for thumbnails, which are small
  def finish
    paint_next until done?
    @canvas
  end
end

module Wallpapers
  DEFAULT = 'Aurora'.freeze
  NAMES = [DEFAULT, 'Sunset Peaks', 'Deep Sea', 'Honeycomb', 'Twilight'].freeze

  @current = DEFAULT
  @job = nil
  @painting = false
  @aurora = nil

  # the name of the wallpaper on the desktop, or of the one being painted
  def self.current = @current

  # how far the wallpaper being painted is (0 to 100), or -1 when none is
  def self.percent
    job = @job
    job ? job.percent : -1
  end

  # the boot wallpaper, kept so that going back to it costs nothing
  def self.keep_default(canvas)
    @aurora = canvas
  end

  def self.design(name)
    case name
    when 'Sunset Peaks' then SunsetPeaksWallpaper.new
    when 'Deep Sea' then DeepSeaWallpaper.new
    when 'Honeycomb' then HoneycombWallpaper.new
    else TwilightWallpaper.new
    end
  end

  # Puts the named wallpaper on the desktop: Aurora at once, the others
  # when the painting task has finished them.
  def self.choose(name)
    return unless NAMES.include?(name)

    @current = name
    if name == DEFAULT
      @job = nil
      aurora = @aurora
      RubyOS.wm.wallpaper = aurora if aurora
      return
    end
    @job = WallpaperJob.new(design(name), RubyOS.wm.w, RubyOS.wm.h)
    # by name, not by a flag: the task may have been ended from outside
    return if RubyOS.sched.tasks.any? { |task| task.name == 'wallpaper' }

    RubyOS.sched.spawn('wallpaper') { paint_task }
  end

  # Runs as a task. Choosing another wallpaper meanwhile replaces @job,
  # and the task goes on with the new one.
  def self.paint_task
    while (job = @job)
      job.step
      if job.done?
        RubyOS.wm.wallpaper = job.canvas
        Serial.log "RubyOS: wallpaper #{job.name} painted in #{job.age_ms} ms"
        @job = nil if job.equal?(@job)
      end
      Fiber.yield
    end
  end

  # a small picture of the wallpaper for Settings
  def self.thumbnail(name, width, height)
    if name == DEFAULT
      thumbnail = Canvas.new(width, height, 0xFF10131F)
      aurora = @aurora
      thumbnail.scale(aurora, 0, 0, width, height) if aurora
      return thumbnail
    end
    WallpaperJob.new(ThumbnailDesign.new(design(name)), width, height).finish
  end

  # the color at position (0 to 256) along evenly spaced colors, opaque
  def self.ramp(colors, position)
    spans = colors.size - 1
    scaled = position.clamp(0, 256) * spans
    index = [scaled >> 8, spans - 1].min
    Gfx.lerp(colors[index], colors[index + 1], scaled - (index << 8)) | 0xFF000000
  end
end

# A design painted straight at the size of a thumbnail, without scaling.
class ThumbnailDesign < WallpaperDesign
  def initialize(design)
    super()
    @design = design
  end

  def name = @design.name
  def prepare(width, height) = @design.prepare(width, height)
  def paint_row(canvas, row) = @design.paint_row(canvas, row)
  def paint_details(canvas) = @design.paint_details(canvas)
end
