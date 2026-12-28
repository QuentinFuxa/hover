// http.h stub: every exchange fails to connect, with its events on a thread of its own as the contract says.
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>

#include "include/http.h"

struct HVHttp {
  atomic_int refs;
  HVHttpCallback callback;
  void *context;
};

static void release(HVHttp *x) {
  if (atomic_fetch_sub(&x->refs, 1) == 1) free(x);
}

static void *fail(void *p) {
  HVHttp *x = p;
  x->callback(x->context, HV_HTTP_DONE, NULL, HV_E_CONNECT, 0);
  x->callback(x->context, HV_HTTP_FREE, NULL, 0, 0);
  release(x);
  return NULL;
}

HVHttp *hv_http_start(const HVHttpRequest *request, HVHttpCallback callback, void *context) {
  (void)request;
  HVHttp *x = calloc(1, sizeof *x);
  if (!x) return NULL;
  atomic_init(&x->refs, 2);
  x->callback = callback, x->context = context;
  pthread_t t;
  if (pthread_create(&t, NULL, fail, x) != 0) {
    free(x);
    return NULL;
  }
  pthread_detach(t);
  return x;
}
void hv_http_cancel(HVHttp *exchange) { (void)exchange; }
void hv_http_release(HVHttp *exchange) { release(exchange); }
void hv_ws_send(HVHttp *socket, const void *data, uint32_t length, bool text) { (void)socket, (void)data, (void)length, (void)text; }
void hv_ws_close(HVHttp *socket, uint16_t code) { (void)socket, (void)code; }
