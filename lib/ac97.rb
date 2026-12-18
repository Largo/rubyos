# The Intel AC97 sound card (PCI 8086:2415, QEMU's -device AC97), playing
# 16-bit stereo PCM through its bus master DMA engine.
#
# The card reads a ring of 32 buffers listed in a buffer descriptor list
# (BDL). It plays from the current index (CIV) up to the last valid index
# (LVI) and halts there until LVI moves on. A caller submits one buffer of
# mono samples at a time; the driver copies them to both channels.
#
# Without a card the driver keeps time with the timer instead, so a player
# behaves the same, only silently. Either way the driver keeps a copy of
# every buffer's mono samples in a Ruby Array, for visualizers.
class AC97
  VENDOR = 0x8086
  DEVICE = 0x2415

  BUFFERS = 32
  BUFFER_BYTES = 4096
  CARD_FRAMES_PER_BUFFER = BUFFER_BYTES / 4 # a frame: left and right, 16 bits each

  # the native audio mixer (NAM, BAR 0)
  MIXER_RESET = 0x00
  MASTER_VOLUME = 0x02
  PCM_OUT_VOLUME = 0x18
  EXTENDED_AUDIO_ID = 0x28
  EXTENDED_AUDIO_CONTROL = 0x2A
  FRONT_DAC_RATE = 0x2C
  VARIABLE_RATE = 1

  # the bus master (NABM, BAR 1): the PCM out box, and global registers
  PCM_OUT_BDBAR = 0x10
  PCM_OUT_CIV = 0x14
  PCM_OUT_LVI = 0x15
  PCM_OUT_STATUS = 0x16
  PCM_OUT_PICB = 0x18
  PCM_OUT_CONTROL = 0x1B
  GLOBAL_CONTROL = 0x2C
  GLOBAL_STATUS = 0x30

  CONTROL_RUN = 0x01
  CONTROL_RESET = 0x02
  STATUS_HALTED = 0x01
  STATUS_CLEAR_BITS = 0x1C # last valid buffer, completion, FIFO error: write 1 to clear
  COLD_RESET_DONE = 0x02
  CODEC_READY = 0x100
  BUFFER_UNDERRUN_SILENT = 0x4000_0000 # BUP: play zeros after the last buffer

  MUTE = 0x8000
  # The master volume register counts steps of attenuation, 0 (full) to 63.
  # Real codecs take 1.5 dB per step; QEMU's scales the sound linearly with
  # (63 - steps), so the percent is squared to make the slider feel even there.
  QUIETEST_STEP = 63

  PREFERRED_RATE = 22_050
  FIXED_RATE = 48_000

  # buffers to queue before the engine starts, and seconds of sound to keep ahead
  PREFILL_BUFFERS = 3
  LEAD_TENTHS = 7 # enough to ride out a full window redraw under emulation

  # There is one card and 16 MB of DMA memory: every player shares this driver.
  def self.shared
    @shared ||= AC97.new
  end

  # the app playing now: one app at a time has the card
  attr_accessor :owner
  attr_reader :volume_percent

  def initialize
    @owner = nil
    @device = PCI.find(VENDOR, DEVICE)
    @mixer = 0
    @bus_master = 0
    @buffers = 0
    @descriptors = 0
    @card_rate = PREFERRED_RATE
    @volume_percent = 80
    @present = @device >= 0
    allocate_dma_memory if @present
    @present &&= @buffers != 0 && @descriptors != 0 # the 16 MB DMA pool can run out
    set_up_card if @present
    self.volume_percent = @volume_percent
    @repeat = @card_rate >= 44_100 ? 2 : 1
    @recent = Array.new(BUFFERS * samples_per_buffer, 0)
    reset
  end

  def present? = @present

  # Callers render at the sample rate; at 48 kHz every sample plays twice.
  def sample_rate = @card_rate / @repeat
  def samples_per_buffer = CARD_FRAMES_PER_BUFFER / @repeat

  def description = @present ? "AC97 sound card, #{@card_rate} Hz" : 'No sound card'

  # The card's own master volume: heard at once, also for the sound that
  # is already queued. 0 mutes.
  def volume_percent=(percent)
    @volume_percent = percent.clamp(0, 100)
    return unless @present

    steps = QUIETEST_STEP - (QUIETEST_STEP * @volume_percent * @volume_percent / 10_000)
    level = @volume_percent == 0 ? MUTE : (steps << 8) | steps # left and right
    HW.hw_outw(@mixer + MASTER_VOLUME, level)
  end

  # Stops playing and forgets what was queued.
  def reset
    if @present
      HW.hw_outb(@bus_master + PCM_OUT_CONTROL, 0)
      HW.hw_outb(@bus_master + PCM_OUT_CONTROL, CONTROL_RESET)
      wait_until_reset_done
      HW.hw_outl(@bus_master + PCM_OUT_BDBAR, @descriptors)
    end
    @running = false
    @last_index = BUFFERS - 1
    @submitted = 0
    @simulated_frames = 0
    @simulated_at = HW.hw_ticks
  end

  # true while fewer buffers are queued than LEAD_TENTHS of a second
  def wants_samples? = queued_buffers < lead_buffers

  # Copies samples (samples_per_buffer mono Integers) into the next buffer
  # and hands it to the card.
  def submit(samples)
    index = (@last_index + 1) % BUFFERS
    remember(samples, index)
    copy_to_buffer(samples, @buffers + (index * BUFFER_BYTES)) if @present
    @last_index = index
    @submitted += 1
    HW.hw_outb(@bus_master + PCM_OUT_LVI, index) if @present
    start if !@running && @submitted >= PREFILL_BUFFERS
  end

  # Starts a short queue that is still below the prefill.
  def flush_start
    start if !@running && @submitted > 0
  end

  # buffers given to the card and not finished yet, the one playing included
  def queued_buffers
    return 0 if @submitted == 0
    return [@submitted, BUFFERS].min unless @running

    @present ? card_queued_buffers : simulated_queued_buffers
  end

  # samples (at sample_rate) submitted but not heard yet
  def pending_samples
    queued = queued_buffers
    return 0 if queued == 0

    left_in_current = @present ? HW.hw_inw(@bus_master + PCM_OUT_PICB) / 2 : simulated_left_in_current
    (((queued - 1) * CARD_FRAMES_PER_BUFFER) + left_in_current) / @repeat
  end

  # The first count mono samples (at most samples_per_buffer) of the buffer
  # the card plays now, into out: what a visualizer shows.
  def playing_samples(out, count)
    count = samples_per_buffer if count > samples_per_buffer
    first = playing_index * samples_per_buffer
    i = 0
    while i < count
      out[i] = @recent[first + i]
      i += 1
    end
    out
  end

  private

  def lead_buffers = [(@card_rate * LEAD_TENTHS / 10 / CARD_FRAMES_PER_BUFFER) + 1, BUFFERS - 2].min

  # 128 KB of sound and the descriptor list; 0 where the pool is used up
  def allocate_dma_memory
    @buffers = HW.hw_dma(BUFFERS * BUFFER_BYTES)
    @descriptors = HW.hw_dma(BUFFERS * 8)
  end

  def set_up_card
    PCI.enable(@device)
    @mixer = PCI.bar(@device, 0)
    @bus_master = PCI.bar(@device, 1)
    cold_reset
    HW.hw_outw(@mixer + MIXER_RESET, 1)
    HW.hw_outw(@mixer + MASTER_VOLUME, 0) # 0 dB, unmuted
    HW.hw_outw(@mixer + PCM_OUT_VOLUME, 0x0808) # 0 dB, unmuted
    choose_rate
    fill_descriptors
  end

  def cold_reset
    HW.hw_outl(@bus_master + GLOBAL_CONTROL, COLD_RESET_DONE)
    deadline = HW.hw_ticks + 20
    nil while (HW.hw_inl(@bus_master + GLOBAL_STATUS) & CODEC_READY) == 0 && HW.hw_ticks < deadline
  end

  # PREFERRED_RATE when the codec does variable rates, else 48 kHz
  def choose_rate
    @card_rate = FIXED_RATE
    return if (HW.hw_inw(@mixer + EXTENDED_AUDIO_ID) & VARIABLE_RATE) == 0

    control = HW.hw_inw(@mixer + EXTENDED_AUDIO_CONTROL)
    HW.hw_outw(@mixer + EXTENDED_AUDIO_CONTROL, control | VARIABLE_RATE)
    HW.hw_outw(@mixer + FRONT_DAC_RATE, PREFERRED_RATE)
    @card_rate = HW.hw_inw(@mixer + FRONT_DAC_RATE)
    @card_rate = FIXED_RATE if @card_rate < 8000
  end

  # each descriptor: the buffer's physical address (hw_dma memory is mapped
  # one to one), then its length in 16-bit samples and the flags
  def fill_descriptors
    BUFFERS.times do |index|
      entry = @descriptors + (index * 8)
      HW.hw_poke32(entry, @buffers + (index * BUFFER_BYTES))
      HW.hw_poke32(entry + 4, (BUFFER_BYTES / 2) | BUFFER_UNDERRUN_SILENT)
    end
  end

  def wait_until_reset_done
    deadline = HW.hw_ticks + 10
    nil while (HW.hw_inb(@bus_master + PCM_OUT_CONTROL) & CONTROL_RESET) != 0 && HW.hw_ticks < deadline
  end

  def remember(samples, index)
    count = samples_per_buffer
    first = index * count
    i = 0
    while i < count
      @recent[first + i] = samples[i]
      i += 1
    end
  end

  def copy_to_buffer(samples, address)
    count = samples_per_buffer
    i = 0
    while i < count
      sample = samples[i] & 0xFFFF
      frame = sample | (sample << 16)
      HW.hw_poke32(address, frame)
      HW.hw_poke32(address + 4, frame) if @repeat == 2
      address += 4 * @repeat
      i += 1
    end
  end

  def start
    @running = true
    @simulated_at = HW.hw_ticks
    return unless @present

    HW.hw_outw(@bus_master + PCM_OUT_STATUS, STATUS_CLEAR_BITS)
    HW.hw_outb(@bus_master + PCM_OUT_CONTROL, CONTROL_RUN)
  end

  def playing_index
    return (@simulated_frames / CARD_FRAMES_PER_BUFFER) % BUFFERS unless @present

    HW.hw_inb(@bus_master + PCM_OUT_CIV) % BUFFERS
  end

  # The card halts after the last valid buffer and starts again when LVI moves.
  def card_queued_buffers
    status = HW.hw_inw(@bus_master + PCM_OUT_STATUS)
    HW.hw_outw(@bus_master + PCM_OUT_STATUS, status & STATUS_CLEAR_BITS) if (status & STATUS_CLEAR_BITS) != 0
    return 0 if (status & STATUS_HALTED) != 0

    current = HW.hw_inb(@bus_master + PCM_OUT_CIV)
    [((@last_index - current) % BUFFERS) + 1, @submitted].min
  end

  # without a card, the timer plays: frames advance with the ticks
  def simulated_queued_buffers
    now = HW.hw_ticks
    @simulated_frames += (now - @simulated_at) * @card_rate / 100
    @simulated_at = now
    total = @submitted * CARD_FRAMES_PER_BUFFER
    @simulated_frames = total if @simulated_frames > total
    (total - @simulated_frames + CARD_FRAMES_PER_BUFFER - 1) / CARD_FRAMES_PER_BUFFER
  end

  def simulated_left_in_current = CARD_FRAMES_PER_BUFFER - (@simulated_frames % CARD_FRAMES_PER_BUFFER)
end
