/* wasm/net.c: the network card, for web.c */
#include <stdint.h>

#define NET_PCI_DEVICE (5 << 3)

int net_port(long port);
long net_in(long port);
void net_out(long port, long value);
uint32_t net_pci_read(int offset);
int32_t *net_cells(void);
