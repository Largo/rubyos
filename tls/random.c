/* Randomness for the keys. Without it, all of TLS would be for show: whoever
   can guess the keys can read along.

   Two sources, always used together:
   - the processor's own generator (RDSEED, RDRAND), where it has one;
   - the moments at which interrupts arrive (kernel.c, notice_moment), in
     cycles of the processor. Nobody can foretell their last digits. Each is
     counted as one bit at most.
   SHA-256 mixes them into a state that is never given out itself. The first
   numbers are given out only when the processor's generator has answered or
   256 moments were counted, a few seconds after the start. */
#define MBEDTLS_DECLARE_PRIVATE_IDENTIFIERS
#include <stdint.h>
#include <string.h>
#include <cpuid.h>
#include <psa/crypto.h>
#include <mbedtls/platform.h>
#include <mbedtls/platform_util.h>
#include <mbedtls/private/sha256.h>
#include "tls.h"

#define ENOUGH_MOMENTS 256
#define CPU_NUMBERS 8
#define TRIES 32
#define HASH_BYTES 32

static unsigned char state[HASH_BYTES];
static uint64_t handed_out;
static int seeded;

static int has_rdrand(void) {
  unsigned a, b, c, d;
  return __get_cpuid(1, &a, &b, &c, &d) && (c & bit_RDRND);
}

static int has_rdseed(void) {
  unsigned a, b, c, d;
  return __get_cpuid_count(7, 0, &a, &b, &c, &d) && (b & bit_RDSEED);
}

/* one number of the processor's generator; 0 when it has none to give */
static int cpu_number(int seed, uint64_t *number) {
  for (int i = 0; i < TRIES; i++) {
    unsigned char ok;
    if (seed) __asm__ volatile("rdseed %0; setc %1" : "=r"(*number), "=qm"(ok) :: "cc");
    else __asm__ volatile("rdrand %0; setc %1" : "=r"(*number), "=qm"(ok) :: "cc");
    if (ok) return 1;
    __asm__ volatile("pause");
  }
  return 0;
}

/* Fills numbers; 0 when there is no generator, or a broken one: some
   processors were known to answer the same number for ever. */
static int cpu_numbers(uint64_t numbers[CPU_NUMBERS]) {
  int rdrand = has_rdrand(), rdseed = has_rdseed();
  if (!rdrand && !rdseed) return 0;
  for (int i = 0; i < CPU_NUMBERS; i++) {
    if (!(rdseed && cpu_number(1, &numbers[i])) && !(rdrand && cpu_number(0, &numbers[i]))) return 0;
    for (int j = 0; j < i; j++) if (numbers[j] == numbers[i]) return 0;
  }
  return 1;
}

/* the state and what is new become the next state */
static int stir(int cpu, const uint64_t numbers[CPU_NUMBERS]) {
  uint64_t moments[MOMENT_WORDS];
  mbedtls_sha256_context hash;
  take_moments(moments);
  mbedtls_sha256_init(&hash);
  int failed = mbedtls_sha256_starts(&hash, 0) || mbedtls_sha256_update(&hash, state, sizeof state) ||
               mbedtls_sha256_update(&hash, (const unsigned char *)moments, sizeof moments) ||
               (cpu && mbedtls_sha256_update(&hash, (const unsigned char *)numbers, CPU_NUMBERS * sizeof *numbers)) ||
               mbedtls_sha256_finish(&hash, state);
  mbedtls_sha256_free(&hash);
  mbedtls_platform_zeroize(moments, sizeof moments);
  return failed;
}

/* enough to give out numbers that nobody can guess? */
int random_ready(void) {
  uint64_t numbers[CPU_NUMBERS];
  if (seeded) return 1;
  int cpu = cpu_numbers(numbers);
  if (!cpu && counted_moments() < ENOUGH_MOMENTS) return 0;
  seeded = !stir(cpu, numbers);
  mbedtls_platform_zeroize(numbers, sizeof numbers);
  return seeded;
}

/* Mbed TLS seeds its own generator (CTR_DRBG) with this, and again from time to time */
int mbedtls_platform_get_entropy(psa_driver_get_entropy_flags_t flags, size_t *estimate_bits, unsigned char *output,
                                 size_t output_size) {
  uint64_t numbers[CPU_NUMBERS];
  unsigned char block[HASH_BYTES], input[1 + HASH_BYTES + sizeof handed_out];
  int failed, cpu;
  if (flags) return PSA_ERROR_NOT_SUPPORTED;
  if (!random_ready()) return PSA_ERROR_INSUFFICIENT_ENTROPY;
  cpu = cpu_numbers(numbers);
  failed = stir(cpu, numbers);
  for (size_t at = 0; at < output_size && !failed; at += HASH_BYTES) {
    size_t length = output_size - at < HASH_BYTES ? output_size - at : HASH_BYTES;
    input[0] = 1;                                    /* numbers to give out, not a next state */
    memcpy(input + 1, state, HASH_BYTES);
    memcpy(input + 1 + HASH_BYTES, &handed_out, sizeof handed_out);
    handed_out++;
    failed = mbedtls_sha256(input, sizeof input, block, 0);
    memcpy(output + at, block, length);
  }
  if (!failed) failed = mbedtls_sha256(state, sizeof state, state, 0);  /* what was given out cannot be found from it */
  mbedtls_platform_zeroize(numbers, sizeof numbers);
  mbedtls_platform_zeroize(block, sizeof block);
  mbedtls_platform_zeroize(input, sizeof input);
  if (failed) return PSA_ERROR_INSUFFICIENT_ENTROPY;
  *estimate_bits = 8 * output_size;
  return 0;
}
