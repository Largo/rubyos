# Bulk endpoints: the ones that carry as much as fits, for USB network
# adapters (lib/usb/usb_network.rb). Several transfers are queued at a time,
# so the device can go on while the driver looks at what came.

# The buffers' memory. Taken once, for the first adapter, and kept for the
# next. A transfer's buffer must not cross a 64 KB boundary, so the memory
# starts on one.
module UsbBulkMemory
  BOUNDARY = 0x10000
  RECEIVE_BUFFERS = 4
  RECEIVE_BYTES = 16_384
  SEND_BUFFERS = 16
  SEND_BYTES = 2048
  BYTES = (RECEIVE_BUFFERS * RECEIVE_BYTES) + (SEND_BUFFERS * SEND_BYTES)
  @start = 0

  def self.available?
    if @start == 0
      memory = HW.hw_dma(BYTES + BOUNDARY - 4096)
      @start = (memory + BOUNDARY - 1) / BOUNDARY * BOUNDARY
    end
    @start != 0
  end

  def self.receive_buffer(index) = @start + (index * RECEIVE_BYTES)
  def self.send_buffer(index) = @start + (RECEIVE_BUFFERS * RECEIVE_BYTES) + (index * SEND_BYTES)
end

# An endpoint of either direction: its ring, and restarting it after an error.
class UsbBulkEndpoint
  MOST_ERRORS = 10 # in a row; then the endpoint is given up

  def initialize(device, address, packet_size, buffers)
    @device = device
    @address = address
    @packet_size = packet_size
    @ring = TrbRing.new
    @transfers = Array.new(buffers, 0) # each buffer's TRB while it is under way, else 0
    @errors = 0
  end

  def allocated? = @ring.allocated?
  def release = @ring.release
  def given_up? = @errors > MOST_ERRORS

  # the endpoint's context index: twice its number, plus one going in
  def index = ((@address & 0x0F) * 2) + (@address >> 7)

  # [context index, packet size, interval, ring, type], for UsbDevice#configured?
  def endpoint
    type = @address & 0x80 == 0 ? UsbDevice::BULK_OUT_TYPE : UsbDevice::BULK_IN_TYPE
    [index, @packet_size, 0, @ring, type]
  end

  private

  # the buffer the event is about, free again; -1 for none of ours
  def finished_buffer(event)
    pointer = event.pointer
    buffer = pointer == 0 ? -1 : (@transfers.index(pointer) || -1)
    @transfers[buffer] = 0 if buffer >= 0
    buffer
  end

  # after a failed transfer: the ones queued behind it are dropped as well
  def restart
    @errors += 1
    @transfers.fill(0)
    @device.restart_bulk(index, @address, @ring) unless given_up?
  end
end

# Bulk IN: every buffer waits for data.
class UsbBulkIn < UsbBulkEndpoint
  def initialize(device, address, packet_size)
    super(device, address, packet_size, UsbBulkMemory::RECEIVE_BUFFERS)
  end

  # queues every buffer that is not waiting already
  def ask
    return if given_up?

    @transfers.each_with_index do |transfer, buffer|
      next if transfer != 0

      @transfers[buffer] = @device.controller.request_bulk(@device.slot, index, @ring,
                                                           UsbBulkMemory.receive_buffer(buffer),
                                                           UsbBulkMemory::RECEIVE_BYTES, false)
    end
  end

  # What the event brought, as [address, length]; a length of 0 for nothing.
  # Call ask when the data has been read.
  def take(event)
    unless event.ok?
      restart
      return [0, 0]
    end
    buffer = finished_buffer(event)
    return [0, 0] if buffer < 0

    @errors = 0
    [UsbBulkMemory.receive_buffer(buffer), UsbBulkMemory::RECEIVE_BYTES - event.bytes_left]
  end
end

# Bulk OUT: a buffer is free until something is sent from it.
class UsbBulkOut < UsbBulkEndpoint
  def initialize(device, address, packet_size)
    super(device, address, packet_size, UsbBulkMemory::SEND_BUFFERS)
  end

  # the number of a free buffer, or -1 when all are under way
  def free_buffer = given_up? ? -1 : (@transfers.index(0) || -1)

  def transmit(buffer, length)
    @transfers[buffer] = @device.controller.request_bulk(@device.slot, index, @ring, UsbBulkMemory.send_buffer(buffer),
                                                         length, length % @packet_size == 0)
  end

  def sent(event)
    return restart unless event.ok?

    @errors = 0
    finished_buffer(event)
  end
end
