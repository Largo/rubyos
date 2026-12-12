/* The network card of the WebAssembly port: a Realtek RTL8139 as far as the
 * Ruby driver uses one (lib/rtl8139.rb), so that the driver and the whole
 * network stack above it (lib/net) are the same as on the PC.
 *
 * A real card puts frames on a cable. This one's cable ends in the page
 * (web/net.js), which shares the memory: a frame the driver sends goes into
 * one ring of slots here, and the page puts the frames that come back into
 * another. From there they go into the driver's receive ring, behind the
 * header a real card writes, when the driver asks whether anything arrived.
 */
#include <emscripten.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "net.h"

#define PORTS 0xC200
#define PORT_COUNT 0x100
#define RECEIVE_RING_BYTES 8192      /* the driver's; a frame at its end runs on past it */
#define FRAME_SLOTS 64
#define SLOT_BYTES 1600              /* a length of four bytes, then the frame */
#define LONGEST_FRAME (SLOT_BYTES - 4)

enum { MAC_ADDRESS = 0x00, TRANSMIT_STATUS = 0x10, TRANSMIT_ADDRESS = 0x20, RECEIVE_BUFFER = 0x30, COMMAND = 0x37,
       READ_POINTER = 0x38, WRITE_POINTER = 0x3A };
enum { BUFFER_EMPTY = 0x01, TRANSMITTER_ON = 0x04, RECEIVER_ON = 0x08, RESET = 0x10 };
enum { TRANSMIT_DONE = 0x2000, TRANSMIT_OK = 0x8000, LENGTH_BITS = 0x1FFF, RECEIVED_OK = 0x0001 };

/* frames on their way: written counts the frames put in, read the frames taken out */
struct frame_ring {
  volatile int32_t written, read;
  uint8_t slots[FRAME_SLOTS][SLOT_BYTES];
};

/* What the page reads, in this order (web/net.js) */
enum { TO_PAGE, FROM_PAGE, SLOTS, SLOT_SIZE, CELLS };
static volatile int32_t cells[CELLS];

static const uint8_t mac[6] = { 0x52, 0x54, 0x00, 0x12, 0x34, 0x56 }; /* QEMU's default as well */
static struct frame_ring *to_page, *from_page;
static uint32_t transmit_status[4], transmit_address[4];
static uint32_t receive_buffer;      /* the driver's ring, where it says */
static int write_at, read_at;        /* in that ring */
static int command;

int32_t *net_cells(void) {
  if (!to_page) {
    to_page = calloc(1, sizeof *to_page);
    from_page = calloc(1, sizeof *from_page);
    cells[TO_PAGE] = (int32_t)(uintptr_t)to_page;
    cells[FROM_PAGE] = (int32_t)(uintptr_t)from_page;
    cells[SLOTS] = FRAME_SLOTS;
    cells[SLOT_SIZE] = SLOT_BYTES;
  }
  return (int32_t *)cells;
}

int net_port(long port) { return port >= PORTS && port < PORTS + PORT_COUNT; }

/* PCI 00:05.0 */
uint32_t net_pci_read(int offset) {
  switch (offset) {
  case 0x00: return 0x813910ECu;     /* device 8139, vendor 10EC */
  case 0x08: return 0x02000020u;     /* class: network, Ethernet */
  case 0x10: return PORTS | 1;       /* I/O ports */
  default: return 0;
  }
}

/* a frame from the driver's buffer onto the cable; with no room it is lost, as on a real one */
static void transmit(int buffer, uint32_t length) {
  net_cells();
  int32_t written = __atomic_load_n(&to_page->written, __ATOMIC_SEQ_CST);
  if (length <= LONGEST_FRAME && written - __atomic_load_n(&to_page->read, __ATOMIC_SEQ_CST) < FRAME_SLOTS) {
    uint8_t *slot = to_page->slots[(uint32_t)written % FRAME_SLOTS];
    memcpy(slot, &length, 4);
    memcpy(slot + 4, (void *)(uintptr_t)transmit_address[buffer], length);
    __atomic_store_n(&to_page->written, written + 1, __ATOMIC_SEQ_CST);
  }
  transmit_status[buffer] = length | TRANSMIT_DONE | TRANSMIT_OK;
}

/* Frames from the cable into the driver's ring, as long as they fit: the
   card's status and the length with a checksum of four bytes, the frame,
   and on to the next multiple of four. */
static void receive(void) {
  net_cells();
  if (!(command & RECEIVER_ON) || !receive_buffer) return;
  for (;;) {
    int32_t read = __atomic_load_n(&from_page->read, __ATOMIC_SEQ_CST);
    if (read == __atomic_load_n(&from_page->written, __ATOMIC_SEQ_CST)) return;
    uint8_t *slot = from_page->slots[(uint32_t)read % FRAME_SLOTS];
    uint32_t length;
    memcpy(&length, slot, 4);
    int taken = (4 + length + 4 + 3) & ~3;
    int used = (write_at - read_at + RECEIVE_RING_BYTES) % RECEIVE_RING_BYTES;
    if (used + taken >= RECEIVE_RING_BYTES) return;
    uint8_t *header = (uint8_t *)(uintptr_t)receive_buffer + write_at;
    uint16_t status = RECEIVED_OK, with_checksum = length + 4;
    memcpy(header, &status, 2);
    memcpy(header + 2, &with_checksum, 2);
    memcpy(header + 4, slot + 4, length);
    memset(header + 4 + length, 0, 4);
    write_at = (write_at + taken) % RECEIVE_RING_BYTES;
    __atomic_store_n(&from_page->read, read + 1, __ATOMIC_SEQ_CST);
  }
}

long net_in(long port) {
  int reg = port - PORTS;
  if (reg < 6) return mac[reg];
  if (reg >= TRANSMIT_STATUS && reg < TRANSMIT_ADDRESS) return transmit_status[(reg - TRANSMIT_STATUS) / 4];
  if (reg == COMMAND) {
    receive();
    return command | (write_at == read_at ? BUFFER_EMPTY : 0);
  }
  if (reg == WRITE_POINTER) return write_at;
  return 0;
}

void net_out(long port, long value) {
  int reg = port - PORTS;
  if (reg >= TRANSMIT_STATUS && reg < TRANSMIT_ADDRESS) transmit((reg - TRANSMIT_STATUS) / 4, value & LENGTH_BITS);
  else if (reg >= TRANSMIT_ADDRESS && reg < RECEIVE_BUFFER) transmit_address[(reg - TRANSMIT_ADDRESS) / 4] = value;
  else if (reg == RECEIVE_BUFFER) { receive_buffer = value; write_at = read_at = 0; }
  else if (reg == READ_POINTER) read_at = ((value & 0xFFFF) + 16) % RECEIVE_RING_BYTES;
  else if (reg == COMMAND) {
    if (value & RESET) { command = 0; receive_buffer = 0; write_at = read_at = 0; }
    else command = value & (RECEIVER_ON | TRANSMITTER_ON);
  }
}
