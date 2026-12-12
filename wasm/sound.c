/* The sound card of the WebAssembly port: an Intel AC97 as far as the Ruby
 * driver uses one (lib/ac97.rb), so that the driver is the same as on the PC.
 *
 * A real card reads the ring of buffers the driver fills, at the sample rate,
 * and says in its registers how far it is. This one does the same by the
 * clock. The sound itself is made by the page (web/sound.js): it shares the
 * memory, sees in sound_cells which buffers are valid, and plays them with
 * WebAudio. The two keep in step because both go through the buffers in
 * order and at the same rate.
 */
#include <emscripten.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include "sound.h"

#define MIXER_PORTS 0xC000           /* BAR 0: the mixer's registers */
#define BUS_MASTER_PORTS 0xC100      /* BAR 1: the DMA engine's */
#define RING_BUFFERS 32

enum { MASTER_VOLUME = 0x02, EXTENDED_AUDIO_ID = 0x28, EXTENDED_AUDIO_CONTROL = 0x2A, FRONT_DAC_RATE = 0x2C };
enum { BDBAR = 0x10, CIV = 0x14, LVI = 0x15, STATUS = 0x16, PICB = 0x18, CONTROL = 0x1B, GLOBAL_STATUS = 0x30 };
enum { RUN = 1, RESET = 2, HALTED = 1, LAST_BUFFER_DONE = 4, CLEARABLE = 0x1C, CODEC_READY = 0x100 };

/* What the page reads, in this order (web/sound.js) */
enum { GENERATION, RUNNING, RATE, DESCRIPTORS, VALID_BUFFERS, VOLUME, CELLS };
static volatile int32_t cells[CELLS];

static uint16_t extended_control;
static int last_valid = RING_BUFFERS - 1; /* LVI */
static int status_bits;
static double played_frames;         /* since the last reset */
static double clock_at;              /* when played_frames was brought up to date */

int32_t *sound_cells(void) { return (int32_t *)cells; }

static uint32_t descriptor(int index, int word) {
  uint32_t value;
  memcpy(&value, (void *)(uintptr_t)((uint32_t)cells[DESCRIPTORS] + index * 8 + word * 4), 4);
  return value;
}

/* frames in the buffer at this place of the ring: its length counts 16-bit samples, two a frame */
static double frames_of(int index) { return (descriptor(index, 1) & 0xFFFF) / 2; }

/* the frames of all the buffers the driver made valid since the reset; they are all one size */
static double valid_frames(void) { return cells[VALID_BUFFERS] * frames_of(0); }

/* plays on by the clock, up to the last valid buffer */
static void advance(void) {
  double now = emscripten_get_now();
  if (cells[RUNNING] && cells[DESCRIPTORS]) {
    double limit = valid_frames();
    if (played_frames < limit) {
      played_frames += (now - clock_at) * cells[RATE] / 1000;
      if (played_frames >= limit) { played_frames = limit; status_bits |= LAST_BUFFER_DONE; }
    }
  }
  clock_at = now;
}

static int halted(void) { return !cells[RUNNING] || !cells[DESCRIPTORS] || played_frames >= valid_frames(); }

static void reset(void) {
  cells[RUNNING] = 0;
  cells[VALID_BUFFERS] = 0;
  cells[DESCRIPTORS] = 0;
  __atomic_add_fetch(&cells[GENERATION], 1, __ATOMIC_SEQ_CST); /* the page drops what it has queued */
  last_valid = RING_BUFFERS - 1;
  status_bits = 0;
  played_frames = 0;
}

int sound_port(long port) { return port >= MIXER_PORTS && port < BUS_MASTER_PORTS + 0x40; }

/* PCI 00:04.0, where QEMU puts the card too */
uint32_t sound_pci_read(int offset) {
  switch (offset) {
  case 0x00: return 0x24158086u;     /* device 2415, vendor 8086 */
  case 0x08: return 0x04010000u;     /* class: multimedia, audio */
  case 0x10: return MIXER_PORTS | 1; /* I/O ports */
  case 0x14: return BUS_MASTER_PORTS | 1;
  default: return 0;
  }
}

void sound_out(long port, long value) {
  if (port < BUS_MASTER_PORTS) {
    int reg = port - MIXER_PORTS;
    if (reg == MASTER_VOLUME) cells[VOLUME] = value & 0xFFFF;
    else if (reg == EXTENDED_AUDIO_CONTROL) extended_control = value;
    else if (reg == FRONT_DAC_RATE) cells[RATE] = value;
    return;
  }
  advance();
  switch (port - BUS_MASTER_PORTS) {
  case BDBAR: cells[DESCRIPTORS] = (int32_t)value; break;
  case LVI:
    value %= RING_BUFFERS;
    cells[VALID_BUFFERS] += (value - last_valid + RING_BUFFERS) % RING_BUFFERS;
    last_valid = value;
    break;
  case STATUS: status_bits &= ~(value & CLEARABLE); break; /* write 1 to clear */
  case CONTROL:
    if (value & RESET) reset();
    else cells[RUNNING] = value & RUN;
    break;
  }
}

long sound_in(long port) {
  if (port < BUS_MASTER_PORTS) {
    switch (port - MIXER_PORTS) {
    case MASTER_VOLUME: return cells[VOLUME];
    case EXTENDED_AUDIO_ID: return 1;  /* variable rate */
    case EXTENDED_AUDIO_CONTROL: return extended_control;
    case FRONT_DAC_RATE: return cells[RATE];
    default: return 0;
    }
  }
  advance();
  double size = cells[DESCRIPTORS] ? frames_of(0) : 1;
  int at_end = played_frames >= valid_frames() && cells[VALID_BUFFERS] > 0;
  switch (port - BUS_MASTER_PORTS) {
  case CIV: return at_end ? last_valid : (long)(played_frames / size) % RING_BUFFERS;
  case LVI: return last_valid;
  case STATUS: return status_bits | (halted() ? HALTED : 0);
  case PICB: return at_end ? 0 : (long)(size - fmod(played_frames, size)) * 2; /* in samples */
  case CONTROL: return cells[RUNNING] ? RUN : 0; /* a reset is done at once */
  case GLOBAL_STATUS: return CODEC_READY;
  default: return 0;
  }
}
