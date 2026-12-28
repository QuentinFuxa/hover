// desk.h stubs: no input watch, an empty clipboard, no camera.
#include <stdlib.h>

#include "include/desk.h"

struct hv_watch {
  int unused;
};

hv_watch *hv_watch_start(hv_input_seen seen, void *context) {
  (void)seen, (void)context;
  return calloc(1, sizeof(hv_watch));
}
void hv_watch_stop(hv_watch *watch) { free(watch); }

uint32_t hv_clip_count(void) { return 0; }
bool hv_clip_clear(void) { return false; }
bool hv_clip_put(const char *format, const uint8_t *data, int32_t count) {
  (void)format, (void)data, (void)count;
  return false;
}
bool hv_clip_get(const char *format, uint8_t **data, int32_t *count) {
  (void)format;
  *data = NULL, *count = 0;
  return false;
}
bool hv_clip_formats(char **names, int32_t *count) {
  *names = NULL, *count = 0;
  return false;
}

int32_t hv_camera(double settle, uint8_t **pixels, int32_t *width, int32_t *height) {
  (void)settle;
  *pixels = NULL, *width = *height = 0;
  return 2;
}
