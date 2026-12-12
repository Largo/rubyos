/* wasm/disk.c: the hard disk, for web.c */
#include <stdint.h>

int disk_port(long port);
long disk_in(long port);
void disk_out(long port, long value);
int32_t *disk_cells(void);
