// image.h stubs: nothing decodes, encodes, captures or reads.
#include <stdlib.h>
#include <string.h>

#include "include/image.h"

void hv_image_free(void *data) { free(data); }
bool hv_image_decode(const uint8_t *data, int32_t size, int32_t side, uint8_t **pixels, int32_t *width, int32_t *height) {
  (void)data, (void)size, (void)side, (void)width, (void)height;
  *pixels = NULL;
  return false;
}
bool hv_image_encode(const uint8_t *pixels, int32_t width, int32_t height, int32_t format, float quality, uint8_t **data, int32_t *size) {
  (void)pixels, (void)width, (void)height, (void)format, (void)quality, (void)size;
  *data = NULL;
  return false;
}
void hv_image_scale(const uint8_t *from, int32_t width, int32_t height, int32_t stride, uint8_t *to, int32_t to_width, int32_t to_height, int32_t to_stride) {
  (void)from, (void)width, (void)height, (void)stride, (void)to, (void)to_width, (void)to_height, (void)to_stride;
}
void hv_image_gray(const uint8_t *from, int32_t width, int32_t height, int32_t stride, uint8_t *to, int32_t to_stride) {
  (void)from, (void)width, (void)height, (void)stride, (void)to, (void)to_stride;
}
int32_t hv_image_text(uint8_t *pixels, int32_t width, int32_t height, const wchar_t *text, int32_t x, int32_t y, int32_t size, bool bold, uint32_t rgb) {
  (void)pixels, (void)width, (void)height, (void)text, (void)x, (void)y, (void)size, (void)bold, (void)rgb;
  return 0;
}
bool hv_capture_desktop(HVRect part, int32_t width, int32_t height, bool pointer, const HVRect *masked, int32_t count, uint8_t *pixels) {
  (void)part, (void)width, (void)height, (void)pointer, (void)masked, (void)count, (void)pixels;
  return false;
}
bool hv_capture_window(int64_t window, HVRect frame, uint8_t *pixels) {
  (void)window, (void)frame, (void)pixels;
  return false;
}
int32_t hv_image_changes(const uint8_t *a, const uint8_t *b, int32_t width, int32_t height, HVRect *changes, int32_t most) {
  (void)a, (void)b, (void)width, (void)height, (void)changes, (void)most;
  return -1;
}
int32_t hv_ocr(const uint8_t *pixels, int32_t width, int32_t height, const wchar_t *const *languages, HVWord **words) {
  (void)pixels, (void)width, (void)height, (void)languages;
  *words = NULL;
  return -1;
}
