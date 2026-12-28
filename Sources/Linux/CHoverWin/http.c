// http.h over libcurl. Each exchange runs on a thread of its own, which delivers its events one at a time as curl receives them.
// Redirects are not followed, no cookie is kept, nothing is cached. Connections, DNS answers and TLS sessions are shared between
// exchanges so that a model's next call reuses the last one's connection.
#define _GNU_SOURCE
#include <curl/curl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "include/http.h"
#include "text.h"

/// WinHTTP's errors for what has no HV_E_ name.
enum { HV_E_INTERNAL = 12004, HV_E_URL = 12005, HV_E_SCHEME = 12006 };

struct HVHttp {
  atomic_int refs;  // the caller's, and the exchange's own until HV_HTTP_FREE
  atomic_bool cancelled;
  HVHttpCallback callback;
  void *context;
  CURLM *multi;  // made with the exchange, so that hv_http_cancel can wake its thread
  char *url, *method;
  struct curl_slist *headers;
  uint8_t *body;
  uint32_t body_length;
  bool direct, websocket, broken;  // broken: something could not be allocated
  int32_t timeout_ms;

  // Only on the exchange's thread.
  CURL *easy;
  char *head;  // the answer's header lines so far
  size_t head_length;
  bool sent;
  curl_off_t up, down;
  struct timespec progress;
};

static pthread_once_t once = PTHREAD_ONCE_INIT;
static CURLSH *share;
static pthread_mutex_t share_locks[CURL_LOCK_DATA_LAST];

static void lock_share(CURL *e, curl_lock_data data, curl_lock_access access, void *u) {
  (void)e, (void)access, (void)u;
  pthread_mutex_lock(&share_locks[data]);
}
static void unlock_share(CURL *e, curl_lock_data data, void *u) {
  (void)e, (void)u;
  pthread_mutex_unlock(&share_locks[data]);
}

static void start_curl(void) {
  curl_global_init(CURL_GLOBAL_DEFAULT);
  for (int i = 0; i < CURL_LOCK_DATA_LAST; i++) pthread_mutex_init(&share_locks[i], NULL);
  share = curl_share_init();
  if (!share) return;
  curl_share_setopt(share, CURLSHOPT_LOCKFUNC, lock_share);
  curl_share_setopt(share, CURLSHOPT_UNLOCKFUNC, unlock_share);
  curl_share_setopt(share, CURLSHOPT_SHARE, CURL_LOCK_DATA_CONNECT);
  curl_share_setopt(share, CURLSHOPT_SHARE, CURL_LOCK_DATA_DNS);
  curl_share_setopt(share, CURLSHOPT_SHARE, CURL_LOCK_DATA_SSL_SESSION);
}

static void release(HVHttp *x) {
  if (atomic_fetch_sub(&x->refs, 1) != 1) return;
  curl_multi_cleanup(x->multi);
  curl_slist_free_all(x->headers);
  free(x->url), free(x->method), free(x->body), free(x->head);
  free(x);
}

static void tell(HVHttp *x, int32_t event, const void *data, int64_t a, int64_t b) { x->callback(x->context, event, data, a, b); }

static void touch(HVHttp *x) { clock_gettime(CLOCK_MONOTONIC, &x->progress); }

static int64_t idle_ms(const HVHttp *x) {
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return (int64_t)(now.tv_sec - x->progress.tv_sec) * 1000 + (now.tv_nsec - x->progress.tv_nsec) / 1000000;
}

static void tell_sent(HVHttp *x) {
  if (x->sent) return;
  x->sent = true;
  tell(x, HV_HTTP_SENT, NULL, 0, 0);
}

static void tell_head(HVHttp *x) {
  long status = 0, version = 0;
  char *ip = NULL;
  curl_easy_getinfo(x->easy, CURLINFO_RESPONSE_CODE, &status);
  curl_easy_getinfo(x->easy, CURLINFO_HTTP_VERSION, &version);
  curl_easy_getinfo(x->easy, CURLINFO_PRIMARY_IP, &ip);
  wchar_t *raw = hvx_wide_from_utf8(x->head, x->head_length);
  HVHttpHead head = {raw ? raw : L"", ip ? ip : "", version == CURL_HTTP_VERSION_2_0};
  tell(x, HV_HTTP_HEAD, &head, status, 0);
  free(raw);
}

/// One header line at a time; a status line starts an answer, an empty line ends it. Interim answers (1xx) are not told.
static size_t on_header(char *line, size_t size, size_t count, void *p) {
  HVHttp *x = p;
  size_t n = size * count;
  if (atomic_load(&x->cancelled)) return 0;
  touch(x);
  tell_sent(x);
  if (n >= 5 && memcmp(line, "HTTP/", 5) == 0) x->head_length = 0;
  char *grown = realloc(x->head, x->head_length + n + 1);
  if (!grown) return 0;
  x->head = grown;
  memcpy(x->head + x->head_length, line, n);
  x->head_length += n;
  x->head[x->head_length] = 0;
  bool blank = (n == 2 && line[0] == '\r') || (n == 1 && line[0] == '\n');
  if (!blank) return n;
  long status = 0;
  curl_easy_getinfo(x->easy, CURLINFO_RESPONSE_CODE, &status);
  if (status >= 200 || status < 100) tell_head(x);
  x->head_length = 0;
  return n;
}

static size_t on_data(char *data, size_t size, size_t count, void *p) {
  HVHttp *x = p;
  size_t n = size * count;
  if (atomic_load(&x->cancelled)) return CURL_WRITEFUNC_ERROR;
  touch(x);
  if (n) tell(x, HV_HTTP_DATA, data, (int64_t)n, 0);
  return n;
}

static int on_progress(void *p, curl_off_t down_total, curl_off_t down, curl_off_t up_total, curl_off_t up) {
  (void)down_total, (void)up_total;
  HVHttp *x = p;
  if (down != x->down || up != x->up) {
    x->down = down, x->up = up;
    touch(x);
  }
  if (x->body_length && up >= (curl_off_t)x->body_length) tell_sent(x);
  return atomic_load(&x->cancelled) ? 1 : 0;
}

static int32_t error_of(CURLcode code) {
  switch (code) {
    case CURLE_OK:
      return 0;
    case CURLE_COULDNT_RESOLVE_HOST:
    case CURLE_COULDNT_RESOLVE_PROXY:
      return HV_E_NAME;
    case CURLE_COULDNT_CONNECT:
      return HV_E_CONNECT;
    case CURLE_OPERATION_TIMEDOUT:
      return HV_E_TIMEOUT;
    case CURLE_SEND_ERROR:
    case CURLE_RECV_ERROR:
    case CURLE_GOT_NOTHING:
    case CURLE_PARTIAL_FILE:
    case CURLE_HTTP2:
    case CURLE_HTTP2_STREAM:
      return HV_E_LOST;
    case CURLE_WEIRD_SERVER_REPLY:
    case CURLE_BAD_CONTENT_ENCODING:
      return HV_E_ANSWER;
    case CURLE_SSL_CONNECT_ERROR:
      return HV_E_TLS;
    case CURLE_PEER_FAILED_VERIFICATION:
    case CURLE_SSL_CACERT_BADFILE:
    case CURLE_SSL_PINNEDPUBKEYNOTMATCH:
      return HV_E_CERT;
    case CURLE_SSL_CERTPROBLEM:
      return HV_E_CLIENT_CERT;
    case CURLE_URL_MALFORMAT:
    case CURLE_UNSUPPORTED_PROTOCOL:
      return HV_E_URL;
    case CURLE_ABORTED_BY_CALLBACK:
    case CURLE_WRITE_ERROR:
      return HV_E_CANCELLED;
    default:
      return HV_E_INTERNAL;
  }
}

static CURL *prepare(HVHttp *x) {
  CURL *e = curl_easy_init();
  if (!e) return NULL;
  curl_easy_setopt(e, CURLOPT_URL, x->url);
  curl_easy_setopt(e, CURLOPT_PATH_AS_IS, 1L);
  curl_easy_setopt(e, CURLOPT_NOSIGNAL, 1L);
  curl_easy_setopt(e, CURLOPT_SHARE, share);
  curl_easy_setopt(e, CURLOPT_USERAGENT, "Hover");
  curl_easy_setopt(e, CURLOPT_HTTPHEADER, x->headers);
  curl_easy_setopt(e, CURLOPT_ACCEPT_ENCODING, "");
  curl_easy_setopt(e, CURLOPT_FOLLOWLOCATION, 0L);
  if (x->direct) curl_easy_setopt(e, CURLOPT_NOPROXY, "*");
  if (x->timeout_ms > 0) curl_easy_setopt(e, CURLOPT_CONNECTTIMEOUT_MS, (long)x->timeout_ms);
  if (strcmp(x->method, "HEAD") == 0) {
    curl_easy_setopt(e, CURLOPT_NOBODY, 1L);
  } else if (x->body_length || (strcmp(x->method, "GET") != 0)) {
    curl_easy_setopt(e, CURLOPT_POSTFIELDSIZE_LARGE, (curl_off_t)x->body_length);
    curl_easy_setopt(e, CURLOPT_POSTFIELDS, x->body ? (const char *)x->body : "");
  }
  if (strcmp(x->method, "GET") != 0 && strcmp(x->method, "HEAD") != 0) curl_easy_setopt(e, CURLOPT_CUSTOMREQUEST, x->method);
  curl_easy_setopt(e, CURLOPT_HEADERFUNCTION, on_header);
  curl_easy_setopt(e, CURLOPT_HEADERDATA, x);
  curl_easy_setopt(e, CURLOPT_WRITEFUNCTION, on_data);
  curl_easy_setopt(e, CURLOPT_WRITEDATA, x);
  curl_easy_setopt(e, CURLOPT_XFERINFOFUNCTION, on_progress);
  curl_easy_setopt(e, CURLOPT_XFERINFODATA, x);
  curl_easy_setopt(e, CURLOPT_NOPROGRESS, 0L);
  return e;
}

/// Drives the transfer until it ends, is cancelled, or makes no progress for `timeout_ms`; the error to tell, 0 for a whole answer.
static int32_t exchange(HVHttp *x) {
  if (x->websocket) return HV_E_SCHEME;  // Ubuntu's libcurl is built without WebSocket support
  if (!x->url) return HV_E_URL;
  if (x->broken || !share || !(x->easy = prepare(x))) return HV_E_INTERNAL;
  curl_multi_add_handle(x->multi, x->easy);
  touch(x);
  CURLcode result = CURLE_OK;
  int32_t error = 0;
  for (int running = 1; running;) {
    if (atomic_load(&x->cancelled)) {
      error = HV_E_CANCELLED;
      break;
    }
    if (curl_multi_perform(x->multi, &running) != CURLM_OK) {
      error = HV_E_INTERNAL;
      break;
    }
    int left;
    for (CURLMsg *m; (m = curl_multi_info_read(x->multi, &left));)
      if (m->msg == CURLMSG_DONE) result = m->data.result;
    if (!running) break;
    int wait = 1000;
    if (x->timeout_ms > 0) {
      int64_t remaining = x->timeout_ms - idle_ms(x);
      if (remaining <= 0) {
        error = HV_E_TIMEOUT;
        break;
      }
      if (remaining < wait) wait = (int)remaining;
    }
    curl_multi_poll(x->multi, NULL, 0, wait, NULL);
  }
  curl_multi_remove_handle(x->multi, x->easy);
  curl_easy_cleanup(x->easy);
  x->easy = NULL;
  if (error) return error;
  return atomic_load(&x->cancelled) && result != CURLE_OK ? HV_E_CANCELLED : error_of(result);
}

static void *run(void *p) {
  HVHttp *x = p;
  tell(x, HV_HTTP_DONE, NULL, exchange(x), 0);
  tell(x, HV_HTTP_FREE, NULL, 0, 0);
  release(x);
  return NULL;
}

static char *url_of(const HVHttpRequest *r) {
  char *host = hvx_utf8_from_wide(r->host), *path = hvx_utf8_from_wide(r->path), *url = NULL;
  if (host && path) {
    bool ipv6 = strchr(host, ':') != NULL;
    const char *scheme = r->websocket ? (r->secure ? "wss" : "ws") : (r->secure ? "https" : "http");
    if (asprintf(&url, "%s://%s%s%s:%u%s%s", scheme, ipv6 ? "[" : "", host, ipv6 ? "]" : "", r->port, path[0] == '/' ? "" : "/", path) < 0) url = NULL;
  }
  free(host), free(path);
  return url;
}

static bool has_header(const char *lines, const char *name) {
  size_t n = strlen(name);  // with its colon
  for (const char *p = lines; p && *p;) {
    if (strncasecmp(p, name, n) == 0) return true;
    p = strchr(p, '\n');
    if (p) p++;
  }
  return false;
}

/// The caller's header lines; curl's own Accept, Content-Type and Expect are taken out where the caller gave none, as WinHTTP adds none.
static struct curl_slist *headers_of(const wchar_t *raw, bool *failed) {
  char *lines = raw ? hvx_utf8_from_wide(raw) : strdup("");
  if (!lines) return *failed = true, NULL;
  struct curl_slist *list = NULL;
  static const char *const removed[] = {"Accept:", "Content-Type:", "Expect:"};
  for (size_t i = 0; i < sizeof removed / sizeof *removed; i++)
    if (!has_header(lines, removed[i])) list = curl_slist_append(list, removed[i]);
  for (char *save = NULL, *line = strtok_r(lines, "\r\n", &save); line; line = strtok_r(NULL, "\r\n", &save))
    list = curl_slist_append(list, line);
  free(lines);
  return list;
}

HVHttp *hv_http_start(const HVHttpRequest *r, HVHttpCallback callback, void *context) {
  pthread_once(&once, start_curl);
  HVHttp *x = calloc(1, sizeof *x);
  if (!x) return NULL;
  atomic_init(&x->refs, 2);
  atomic_init(&x->cancelled, false);
  x->callback = callback, x->context = context;
  x->url = url_of(r);
  x->method = r->method ? hvx_utf8_from_wide(r->method) : strdup("GET");
  bool failed = false;
  x->headers = headers_of(r->headers, &failed);
  x->direct = r->direct, x->websocket = r->websocket, x->timeout_ms = r->timeout_ms;
  x->multi = curl_multi_init();
  if (r->body_length && (x->body = malloc(r->body_length))) {
    memcpy(x->body, r->body, r->body_length);
    x->body_length = r->body_length;
  }
  x->broken = failed || !x->method || !x->multi || (r->body_length && !x->body);
  pthread_t thread;
  if (pthread_create(&thread, NULL, run, x) != 0) {
    atomic_store(&x->refs, 1);
    release(x);
    return NULL;
  }
  pthread_detach(thread);
  return x;
}

void hv_http_cancel(HVHttp *x) {
  atomic_store(&x->cancelled, true);
  curl_multi_wakeup(x->multi);
}

void hv_http_release(HVHttp *x) { release(x); }

void hv_ws_send(HVHttp *socket, const void *data, uint32_t length, bool text) { (void)socket, (void)data, (void)length, (void)text; }
void hv_ws_close(HVHttp *socket, uint16_t code) { (void)socket, (void)code; }
