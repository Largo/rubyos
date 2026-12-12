/* The hard disk of the WebAssembly port: the first IDE disk as far as the
 * Ruby driver uses one (lib/ata.rb), so that the driver and the file system
 * (lib/rubyfs.rb) are the same as on the PC. PIO mode, LBA28: IDENTIFY, READ
 * SECTORS, WRITE SECTORS and CACHE FLUSH.
 *
 * The disk's sectors are memory here, which is lost with the page. What
 * keeps them is the page (web/disk.js): it shares the memory, hands over the
 * image it stored when the kernel starts, and stores the image again each
 * time the driver empties the write cache. So the memory is the disk's write
 * cache, and the browser's storage is its medium.
 */
#include <emscripten.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "disk.h"

#define COMMAND_PORTS 0x1F0          /* the primary channel: data, then the registers */
#define CONTROL_PORT 0x3F6
#define SECTOR_BYTES 512
#define SECTORS 16384                /* 8 MB */

enum { DATA, FEATURES, SECTOR_COUNT, LBA_LOW, LBA_MID, LBA_HIGH, DRIVE, COMMAND, REGISTERS };
enum { IDENTIFY = 0xEC, READ_SECTORS = 0x20, WRITE_SECTORS = 0x30, CACHE_FLUSH = 0xE7 };
enum { ERROR = 0x01, DATA_REQUEST = 0x08, SEEK_COMPLETE = 0x10, READY = 0x40 };
enum { IDLE, READING, WRITING, IDENTIFYING };
/* words of the IDENTIFY answer */
enum { MODEL_WORD = 27, MODEL_WORDS = 20, CAPABILITIES_WORD = 49, LBA_SUPPORTED = 0x200, SECTOR_COUNT_WORD = 60 };

/* What the page reads, in this order (web/disk.js) */
enum { IMAGE, IMAGE_BYTES, FLUSHES, CELLS };
static volatile int32_t cells[CELLS];

static uint8_t *image;
static uint8_t registers[REGISTERS];
static uint8_t sector[SECTOR_BYTES]; /* the one going through the data port */
static int transfer = IDLE;
static int position;                 /* the next byte of sector */
static long next_sector;
static int sectors_left;
static int failed;                   /* the last command named sectors that are not there */

/* copies the image the page stored, if it has one */
EM_JS(void, host_disk_load, (uint8_t *image_address, int bytes), {
  const stored = Module.diskImage;
  if (stored) HEAPU8.set(stored.subarray(0, bytes), Number(image_address));
  Module.diskImage = null;
});

int32_t *disk_cells(void) {
  if (!image) {
    image = calloc(SECTORS, SECTOR_BYTES);
    host_disk_load(image, SECTORS * SECTOR_BYTES);
    cells[IMAGE] = (int32_t)(uintptr_t)image;
    cells[IMAGE_BYTES] = SECTORS * SECTOR_BYTES;
  }
  return (int32_t *)cells;
}

int disk_port(long port) { return (port >= COMMAND_PORTS && port < COMMAND_PORTS + REGISTERS) || port == CONTROL_PORT; }

static void put_word(int index, int value) {
  sector[index * 2] = value & 0xFF;
  sector[index * 2 + 1] = value >> 8;
}

/* who the drive is: its size, that it takes LBA, and a name with the two characters of every word swapped */
static void identify(void) {
  static const char model[MODEL_WORDS * 2 + 1] = "RubyOS browser disk                     ";
  memset(sector, 0, SECTOR_BYTES);
  put_word(CAPABILITIES_WORD, LBA_SUPPORTED);
  put_word(SECTOR_COUNT_WORD, SECTORS & 0xFFFF);
  put_word(SECTOR_COUNT_WORD + 1, SECTORS >> 16);
  for (int word = 0; word < MODEL_WORDS; word++) put_word(MODEL_WORD + word, (model[word * 2] << 8) | model[word * 2 + 1]);
  transfer = IDENTIFYING;
  position = 0;
}

static void load_sector(void) {
  memcpy(sector, image + next_sector * SECTOR_BYTES, SECTOR_BYTES);
  position = 0;
}

static void start(int command) {
  disk_cells();
  failed = 0;
  transfer = IDLE;
  if (command == IDENTIFY) { identify(); return; }
  if (command == CACHE_FLUSH) { __atomic_add_fetch(&cells[FLUSHES], 1, __ATOMIC_SEQ_CST); return; }
  if (command != READ_SECTORS && command != WRITE_SECTORS) { failed = 1; return; }
  next_sector = ((registers[DRIVE] & 0x0F) << 24) | (registers[LBA_HIGH] << 16) | (registers[LBA_MID] << 8) | registers[LBA_LOW];
  sectors_left = registers[SECTOR_COUNT] ? registers[SECTOR_COUNT] : 256;
  if (next_sector + sectors_left > SECTORS) { failed = 1; return; }
  position = 0;
  if (command == READ_SECTORS) { transfer = READING; load_sector(); }
  else transfer = WRITING;
}

/* a sector has gone through the data port: on to the next, or done */
static void sector_done(void) {
  if (transfer == WRITING) memcpy(image + next_sector * SECTOR_BYTES, sector, SECTOR_BYTES);
  next_sector++;
  position = 0;
  if (transfer == IDENTIFYING || --sectors_left == 0) transfer = IDLE;
  else if (transfer == READING) load_sector();
}

static int status(void) {
  return READY | SEEK_COMPLETE | (transfer == IDLE ? 0 : DATA_REQUEST) | (failed ? ERROR : 0);
}

long disk_in(long port) {
  if (port == CONTROL_PORT || port == COMMAND_PORTS + COMMAND) return status();
  if (port != COMMAND_PORTS + DATA) return registers[port - COMMAND_PORTS];
  if (transfer != READING && transfer != IDENTIFYING) return 0xFFFF;
  long word = sector[position] | (sector[position + 1] << 8);
  position += 2;
  if (position == SECTOR_BYTES) sector_done();
  return word;
}

void disk_out(long port, long value) {
  if (port == CONTROL_PORT) return;  /* the driver turns the interrupt off: there is none */
  if (port == COMMAND_PORTS + COMMAND) { start(value & 0xFF); return; }
  if (port != COMMAND_PORTS + DATA) { registers[port - COMMAND_PORTS] = value; return; }
  if (transfer != WRITING) return;
  sector[position] = value & 0xFF;
  sector[position + 1] = (value >> 8) & 0xFF;
  position += 2;
  if (position == SECTOR_BYTES) sector_done();
}
