/* TLS for lib/net/tls.rb: Mbed TLS between queues of bytes.

   Ruby has the TCP connection. It puts in what arrived from the server and
   takes out what is to be sent; on the other side it writes the request and
   reads the answer. Nothing here waits: hw_tls_step does what can be done
   with the bytes there are, and says how the connection stands. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <psa/crypto.h>
#include <mbedtls/error.h>
#include <mbedtls/platform.h>
#include <mbedtls/platform_util.h>
#include <mbedtls/ssl.h>
#include <mbedtls/x509_crt.h>
#include "tls.h"

enum { HANDSHAKE, OPEN, ENDED, FAILED };       /* lib/net/tls.rb has the same */
enum { NO_RANDOMNESS_YET, READY };             /* hw_tls_state; the browser's says -1, no TLS (wasm/web.c) */
#define PIECE 4096
#define FIRST_ROOM 4096

struct queue { unsigned char *bytes; size_t at, end, room; };

struct session {
  mbedtls_ssl_context ssl;
  struct queue arrived, to_send, to_write, answer;
  int state, server_closed;
  char error[256], about[256];
};

static mbedtls_ssl_config config;
static mbedtls_x509_crt roots;
static int configured;
static mbedtls_time_t clock_seconds;           /* since 1970, what Ruby read from the hardware clock */

static int queue_put(struct queue *q, const unsigned char *bytes, size_t count) {
  if (q->at == q->end) q->at = q->end = 0;
  if (q->end + count > q->room) {
    size_t room = q->room ? q->room : FIRST_ROOM;
    while (room < q->end + count) room *= 2;
    unsigned char *larger = malloc(room);
    if (!larger) return 0;
    if (q->end) memcpy(larger, q->bytes, q->end);
    if (q->bytes) mbedtls_platform_zeroize(q->bytes, q->room);
    free(q->bytes);
    q->bytes = larger;
    q->room = room;
  }
  memcpy(q->bytes + q->end, bytes, count);
  q->end += count;
  return 1;
}

static long queue_take(struct queue *q) { return q->at < q->end ? q->bytes[q->at++] : -1; }

static void queue_free(struct queue *q) {
  if (q->bytes) mbedtls_platform_zeroize(q->bytes, q->room);
  free(q->bytes);
}

/* ---- what Mbed TLS calls ---- */

static mbedtls_time_t clock_now(mbedtls_time_t *also) {
  if (also) *also = clock_seconds;
  return clock_seconds;
}

static int send_bytes(void *context, const unsigned char *bytes, size_t count) {
  struct session *s = context;
  return queue_put(&s->to_send, bytes, count) ? (int)count : MBEDTLS_ERR_SSL_ALLOC_FAILED;
}

static int receive_bytes(void *context, unsigned char *bytes, size_t count) {
  struct session *s = context;
  size_t there = s->arrived.end - s->arrived.at;
  if (!there) return s->server_closed ? 0 : MBEDTLS_ERR_SSL_WANT_READ;
  if (count > there) count = there;
  memcpy(bytes, s->arrived.bytes + s->arrived.at, count);
  s->arrived.at += count;
  return (int)count;
}

/* ---- setting up ---- */

/* the same for every connection: the certificates to trust and the rules */
static int configure(void) {
  const unsigned char *root = tls_roots;
  if (configured) return 0;
  mbedtls_platform_set_time(clock_now);
  if (psa_crypto_init()) return -1;
  mbedtls_x509_crt_init(&roots);
  for (unsigned i = 0; i < tls_root_count; root += tls_root_sizes[i++])
    mbedtls_x509_crt_parse_der_nocopy(&roots, root, tls_root_sizes[i]); /* one it cannot read is not trusted */
  mbedtls_ssl_config_init(&config);
  if (mbedtls_ssl_config_defaults(&config, MBEDTLS_SSL_IS_CLIENT, MBEDTLS_SSL_TRANSPORT_STREAM,
                                  MBEDTLS_SSL_PRESET_DEFAULT)) return -1;
  mbedtls_ssl_conf_min_tls_version(&config, MBEDTLS_SSL_VERSION_TLS1_2);
  mbedtls_ssl_conf_authmode(&config, MBEDTLS_SSL_VERIFY_REQUIRED);
  mbedtls_ssl_conf_ca_chain(&config, &roots, NULL);
  configured = 1;
  return 0;
}

/* why the certificate was refused, the most telling reason first */
static const char *certificate_problem(uint32_t flags) {
  if (flags & MBEDTLS_X509_BADCERT_CN_MISMATCH) return "it is for another name";
  if (flags & MBEDTLS_X509_BADCERT_EXPIRED) return "it has expired, or this computer's clock is wrong";
  if (flags & MBEDTLS_X509_BADCERT_FUTURE) return "it is not valid yet, or this computer's clock is wrong";
  if (flags & (MBEDTLS_X509_BADCERT_BAD_MD | MBEDTLS_X509_BADCERT_BAD_PK | MBEDTLS_X509_BADCERT_BAD_KEY))
    return "its signature is of a kind that is no longer safe";
  if (flags & (MBEDTLS_X509_BADCERT_KEY_USAGE | MBEDTLS_X509_BADCERT_EXT_KEY_USAGE | MBEDTLS_X509_BADCERT_NS_CERT_TYPE))
    return "it is not meant for a web server";
  return "no authority that RubyOS trusts has signed it";
}

static void fail(struct session *s, const char *what, int error) {
  char reason[128];
  uint32_t flags = mbedtls_ssl_get_verify_result(&s->ssl);
  s->state = FAILED;
  if (error == MBEDTLS_ERR_X509_CERT_VERIFY_FAILED)
    snprintf(s->error, sizeof s->error, "the server's certificate is not good: %s", certificate_problem(flags));
  else if (error == MBEDTLS_ERR_SSL_CONN_EOF)
    snprintf(s->error, sizeof s->error, "the server closed the connection during the TLS handshake");
  else {
    mbedtls_strerror(error, reason, sizeof reason);
    snprintf(s->error, sizeof s->error, "%s (%s)", what, reason);
  }
}

/* "TLSv1.3, TLS1-3-AES-256-GCM-SHA384, certificate from C=US, O=Let's Encrypt, CN=E7" */
static void describe(struct session *s) {
  char issuer[160] = "?";
  const mbedtls_x509_crt *certificate = mbedtls_ssl_get_peer_cert(&s->ssl);
  if (certificate) mbedtls_x509_dn_gets(issuer, sizeof issuer, &certificate->issuer);
  snprintf(s->about, sizeof s->about, "%s, %s, certificate from %s", mbedtls_ssl_get_version(&s->ssl),
           mbedtls_ssl_get_ciphersuite(&s->ssl), issuer);
}

/* ---- for Ruby (lib/net/tls.rb) ---- */

long hw_tls_state(void) { return random_ready() ? READY : NO_RANDOMNESS_YET; }

/* the time, which decides whether a certificate is valid */
void hw_tls_clock(long seconds) { clock_seconds = seconds; }

/* a connection to the server of this name; 0 when that cannot be */
long hw_tls_open(const char *host) {
  if (!random_ready() || configure()) return 0;
  struct session *s = calloc(1, sizeof *s);
  if (!s) return 0;
  mbedtls_ssl_init(&s->ssl);
  if (mbedtls_ssl_setup(&s->ssl, &config) || mbedtls_ssl_set_hostname(&s->ssl, host)) {
    mbedtls_ssl_free(&s->ssl);
    free(s);
    return 0;
  }
  mbedtls_ssl_set_bio(&s->ssl, s, send_bytes, receive_bytes, NULL);
  return (long)s;
}

static void out_of_memory(struct session *s) {
  s->state = FAILED;
  snprintf(s->error, sizeof s->error, "out of memory");
}

/* a byte from the server, and a byte for it (-1: none) */
void hw_tls_arrived(long session, long byte) {
  struct session *s = (struct session *)session;
  unsigned char value = byte;
  if (!queue_put(&s->arrived, &value, 1)) out_of_memory(s);
}
long hw_tls_to_send(long session) { return queue_take(&((struct session *)session)->to_send); }

/* the server has closed its side of the TCP connection */
void hw_tls_server_closed(long session) { ((struct session *)session)->server_closed = 1; }

/* a byte of the request, and a byte of the answer (-1: none) */
void hw_tls_write(long session, long byte) {
  struct session *s = (struct session *)session;
  unsigned char value = byte;
  if (!queue_put(&s->to_write, &value, 1)) out_of_memory(s);
}
long hw_tls_read(long session) { return queue_take(&((struct session *)session)->answer); }

static int must_wait(int result) {
  return result == MBEDTLS_ERR_SSL_WANT_READ || result == MBEDTLS_ERR_SSL_WANT_WRITE;
}

/* "Wait" can also mean "call again": Mbed TLS says it after a message of its
   own (a ticket), though more has arrived already. */
static int more_to_do(struct session *s) {
  return s->arrived.at < s->arrived.end || mbedtls_ssl_check_pending(&s->ssl);
}

static void send_request(struct session *s) {
  struct queue *q = &s->to_write;
  while (q->at < q->end) {
    int sent = mbedtls_ssl_write(&s->ssl, q->bytes + q->at, q->end - q->at);
    if (must_wait(sent)) return;
    if (sent < 0) { fail(s, "sending failed", sent); return; }
    q->at += sent;
  }
}

static void read_answer(struct session *s) {
  unsigned char piece[PIECE];
  while (s->state == OPEN) {
    int count = mbedtls_ssl_read(&s->ssl, piece, sizeof piece);
    if (must_wait(count)) { if (more_to_do(s)) continue; return; }
    if (count == MBEDTLS_ERR_SSL_RECEIVED_NEW_SESSION_TICKET) continue; /* for a quicker start next time: not used */
    if (count > 0) { if (!queue_put(&s->answer, piece, count)) out_of_memory(s); }
    else if (count == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY) s->state = ENDED;
    else if (count == 0 || count == MBEDTLS_ERR_SSL_CONN_EOF) return; /* TCP ended without a goodbye: Ruby decides */
    else fail(s, "the answer could not be read", count);
  }
}

long hw_tls_step(long session) {
  struct session *s = (struct session *)session;
  if (s->state == HANDSHAKE) {
    int result;
    do result = mbedtls_ssl_handshake(&s->ssl); while (must_wait(result) && more_to_do(s));
    if (must_wait(result)) return s->state;
    if (result) { fail(s, "the TLS handshake failed", result); return s->state; }
    describe(s);
    s->state = OPEN;
  }
  if (s->state == OPEN) send_request(s);
  if (s->state == OPEN) read_answer(s);
  return s->state;
}

const char *hw_tls_error(long session) { return ((struct session *)session)->error; }
const char *hw_tls_about(long session) { return ((struct session *)session)->about; }

/* says goodbye; hw_tls_to_send then has the last bytes */
void hw_tls_goodbye(long session) {
  struct session *s = (struct session *)session;
  if (s->state == OPEN || s->state == ENDED) mbedtls_ssl_close_notify(&s->ssl);
}

void hw_tls_free(long session) {
  struct session *s = (struct session *)session;
  mbedtls_ssl_free(&s->ssl);
  queue_free(&s->arrived);
  queue_free(&s->to_send);
  queue_free(&s->to_write);
  queue_free(&s->answer);
  free(s);
}
