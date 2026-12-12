/* wasm/sound.c: the sound card, for web.c */
#include <stdint.h>

#define SOUND_PCI_DEVICE (4 << 3)

int sound_port(long port);
long sound_in(long port);
void sound_out(long port, long value);
uint32_t sound_pci_read(int offset);
int32_t *sound_cells(void);
