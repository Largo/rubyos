/* Between tls/tls.c, tls/random.c and kernel.c */
#include <stdint.h>

/* kernel.c: the moments of the interrupts, folded into a few words */
#define MOMENT_WORDS 16
int counted_moments(void);           /* how many were hard to foretell */
void take_moments(uint64_t words[MOMENT_WORDS]);

/* tls/random.c */
int random_ready(void);

/* made by tools/roots.rb from tls/roots.pem */
extern const unsigned char tls_roots[];
extern const unsigned int tls_root_sizes[], tls_root_count;
