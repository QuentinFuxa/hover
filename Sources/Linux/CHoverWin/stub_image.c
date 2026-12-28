// image.h stubs for what is not ported yet: capture, text and OCR.
#include <stdlib.h>
#include <string.h>

#include "include/image.h"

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
int32_t hv_ocr(const uint8_t *pixels, int32_t width, int32_t height, const wchar_t *const *languages, HVWord **words) {
  (void)pixels, (void)width, (void)height, (void)languages;
  *words = NULL;
  return -1;
}
