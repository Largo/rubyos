# USB keyboards and mice, for PCs without PS/2 ones, and network adapters
# (lib/usb/usb_network.rb): every xHCI controller, the devices on its root
# ports and behind hubs, and what they type and move, fed into the same
# Keyboard and Mouse the PS/2 drivers fill.
#
# Polled with the rest of the input, once or twice a frame, and by the net
# task when a network adapter is there. Without an xHCI
# controller nothing here does anything, and the firmware keeps a
# controller it is not taken from.
module Usb
  @controllers = []
  @devices = []
  @keyboards = []
  @mice = []
  @hubs = []
  @network_card = nil
  # Root ports whose device failed to set up, as (PCI device << 8) | port.
  # Retried only when a device is plugged in anew: the reset itself queues
  # a port event, and retrying on that would reset the device every frame.
  @failed_ports = []
  @scancodes = []
  @moves = []

  def self.present? = !@controllers.empty?
  def self.keyboard_count = @keyboards.size
  def self.mouse_count = @mice.size
  # the USB network adapter in use, or nil; one that kept failing is given up
  def self.network_card = @network_card&.present? ? @network_card : nil

  # starts every controller and sets up what is plugged in
  def self.start
    XhciPci.controllers.each do |pci_device|
      controller = Xhci.new(pci_device)
      unless controller.started?
        Serial.log "usb: xHCI at #{controller.location} did not start"
        next
      end
      Serial.log "usb: xHCI at #{controller.description}"
      @controllers << controller
      (1..controller.port_count).each { |port| root_port_changed(controller, port) }
    end
  end

  # hands what the devices reported since the last poll to the drivers
  def self.poll(keyboard, mouse)
    return if @controllers.empty?

    take_events
    @keyboards.each { |usb_keyboard| usb_keyboard.repeat(@scancodes) }
    @scancodes.each { |code| keyboard.feed(code) }
    @scancodes = []
    @moves.each { |dx, dy, buttons, wheel| mouse.move_to(mouse.x + dx, mouse.y + dy, buttons, wheel, 0) }
    @moves = []
  end

  # What the controllers have to say. Reports of keys and movements are kept
  # for the next poll.
  def self.take_events
    @controllers.each do |controller|
      controller.poll.each { |event| handle(controller, event) }
    end
  end

  def self.handle(controller, event)
    case event.type
    when XhciEvent::TRANSFER then transfer_done(controller, event)
    when XhciEvent::PORT_CHANGE then root_port_changed(controller, event.port)
    end
  end

  # A report came. A hub's may set up or forget devices, which changes these
  # lists, so the receiver is found first and called after.
  def self.transfer_done(controller, event)
    usb_keyboard = @keyboards.find { |candidate| candidate.pipe.answers?(controller, event) }
    usb_keyboard&.report(usb_keyboard.pipe.take(event), @scancodes)
    usb_mouse = @mice.find { |candidate| candidate.pipe.answers?(controller, event) }
    usb_mouse&.report(usb_mouse.pipe.take(event), @moves)
    hub = @hubs.find { |candidate| candidate.pipe.answers?(controller, event) }
    hub&.report(hub.pipe.take(event))
    card = @network_card
    card.transfer_done(event) if card&.answers?(controller, event)
  end

  # a device was plugged into a root port, or pulled out
  def self.root_port_changed(controller, port)
    connected = controller.connected?(port)
    plugged_anew = controller.connect_changed?(port)
    controller.acknowledge_port(port)
    failed_key = (controller.pci_device << 8) | port
    @failed_ports.delete(failed_key) if plugged_anew || !connected
    known = root_device?(controller, port)
    forget_below(controller, port, 0, 0) if known && !connected
    return if known || !connected || @failed_ports.include?(failed_key)

    attach_root(controller, port)
    @failed_ports << failed_key unless root_device?(controller, port)
  end

  def self.root_device?(controller, port)
    @devices.any? { |device| device.controller.pci_device == controller.pci_device && device.root_port == port }
  end

  # resets the device on a root port and sets it up
  def self.attach_root(controller, port)
    speed = controller.reset_port(port)
    if speed == 0
      Serial.log "usb: port #{port}: no answer to the reset"
      return
    end

    pause = HW.hw_ticks + 2 # the device's reset recovery
    nil while HW.hw_ticks < pause
    attach(controller, port, 0, 0, speed, 0, 0)
  end

  # sets up a device that was just reset, and drives it if it is a keyboard,
  # a mouse, a hub or a network adapter
  def self.attach(controller, root_port, route, depth, speed, tt_slot, tt_port)
    device = UsbDevice.new(controller, root_port, route, depth, speed, tt_slot, tt_port)
    device.set_up
    unless device.ready
      Serial.log "usb: #{device.description}: the device does not answer"
      device.forget
      return
    end
    @devices << device
    if device.hub?
      attach_hub(device)
    elsif device.interfaces.any?(&:boot_hid?)
      attach_input(device)
    else
      attach_network(device)
    end
  end

  # A network adapter, if the device is one. The Network notices the new
  # card by itself. One is used at a time.
  def self.attach_network(device)
    function = device.network_function
    if function.nil?
      Serial.log "usb: #{device.description}: class #{device.device_class}, not used"
    elsif @network_card
      Serial.log "usb: #{device.description}: a second network adapter, not used"
    else
      card = UsbNetworkCard.for(device, function)
      @network_card = card if card.started?
      Serial.log "usb: #{device.description}: #{card.name}#{', did not start' unless @network_card}"
      card.release unless @network_card
    end
  end

  def self.attach_hub(device)
    interface = device.interfaces.find { |candidate| candidate.endpoint != 0 }
    if device.speed == UsbDevice::SUPER_SPEED || !interface
      # a USB 3 hub's USB 2 half, on the root port next to it, is driven instead
      Serial.log "usb: #{device.description}: USB 3 hub, its USB 2 half is used"
      return
    end
    pipe = UsbPipe.new(device, interface)
    return unless pipe.allocated?

    hub = UsbHub.new(pipe)
    @hubs << hub
    Serial.log "usb: #{device.description}: hub"
    Serial.log "usb: #{device.description}: the hub did not start" unless hub.started?
  end

  # the boot keyboards and mice among the device's interfaces
  def self.attach_input(device)
    interfaces = device.interfaces.select { |interface| interface.boot_keyboard? || interface.boot_mouse? }
    pipes = interfaces.map { |interface| UsbPipe.new(device, interface) }
    unless pipes.all?(&:allocated?) && device.configured?(pipes.map(&:endpoint), 0, 0)
      Serial.log "usb: #{device.description}: the device could not be configured"
      return
    end

    pipes.each { |pipe| start_input(device, pipe) }
  end

  def self.start_input(device, pipe)
    if pipe.interface.boot_keyboard?
      usb_keyboard = UsbKeyboard.new(pipe)
      @keyboards << usb_keyboard
      usb_keyboard.set_up
      Serial.log "usb: #{device.description}: keyboard"
    else
      usb_mouse = UsbMouse.new(pipe)
      @mice << usb_mouse
      usb_mouse.set_up
      Serial.log "usb: #{device.description}: mouse"
    end
  end

  # Gives up the devices that hung from a port that is now empty: those on
  # the root port whose route begins with route, depth hubs down.
  def self.forget_below(controller, root_port, route, depth)
    mask = (1 << (4 * depth)) - 1
    gone = @devices.select do |device|
      device.controller.pci_device == controller.pci_device && device.root_port == root_port &&
        device.depth >= depth && device.route & mask == route
    end
    gone.each do |device|
      Serial.log "usb: #{device.description}: unplugged"
      device.forget
    end
    @devices.select!(&:ready)
    @keyboards.each { |usb_keyboard| usb_keyboard.pipe.release unless usb_keyboard.pipe.device.ready }
    @mice.each { |usb_mouse| usb_mouse.pipe.release unless usb_mouse.pipe.device.ready }
    @hubs.each { |hub| hub.pipe.release unless hub.device.ready }
    @keyboards.select! { |usb_keyboard| usb_keyboard.pipe.device.ready }
    @mice.select! { |usb_mouse| usb_mouse.pipe.device.ready }
    @hubs.select! { |hub| hub.device.ready }
    return if @network_card.nil? || @network_card.device.ready

    @network_card.release
    @network_card = nil
  end
end
