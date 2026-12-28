// ax.h stubs, to be replaced by the AT-SPI implementation. Keep hv_free (= free): the other headers' results are freed with it.
#include <stdlib.h>

#include "include/ax.h"

void hv_free(void *p) { free(p); }

bool hv_ax_start(void) { return false; }
void hv_ax_timeout(uint32_t milliseconds) { (void)milliseconds; }
void hv_ax_retain(HVElement *e) { (void)e; }
void hv_ax_release(HVElement *e) { (void)e; }
bool hv_ax_same(HVElement *a, HVElement *b) { return a == b; }

HVStatus hv_ax_at(double x, double y, HVElement **out) {
  (void)x, (void)y;
  *out = NULL;
  return HV_UNREADABLE;
}
HVStatus hv_ax_window(int64_t hwnd, HVElement **out) {
  (void)hwnd;
  *out = NULL;
  return HV_UNREADABLE;
}
HVStatus hv_ax_focused(HVElement **out) {
  *out = NULL;
  return HV_UNREADABLE;
}
HVStatus hv_ax_parent(HVElement *e, HVElement **out) {
  (void)e;
  *out = NULL;
  return HV_UNREADABLE;
}
HVStatus hv_ax_children(HVElement *e, HVElement ***out, int32_t *count) {
  (void)e;
  *out = NULL, *count = 0;
  return HV_UNREADABLE;
}
HVStatus hv_ax_info(HVElement *e, HVInfo *out) {
  (void)e, (void)out;
  return HV_UNREADABLE;
}
void hv_info_free(HVInfo *info) {
  if (!info) return;
  free(info->name), free(info->help), free(info->automation_id), free(info->class_name), free(info->aria_role), free(info->aria_properties);
  info->name = info->help = info->automation_id = info->class_name = info->aria_role = info->aria_properties = NULL;
}

HVStatus hv_ax_value(HVElement *e, uint16_t **out) {
  (void)e;
  *out = NULL;
  return HV_UNREADABLE;
}
HVStatus hv_ax_set_value(HVElement *e, const uint16_t *text) {
  (void)e, (void)text;
  return HV_UNREADABLE;
}
HVStatus hv_ax_toggle_state(HVElement *e, int32_t *out) {
  (void)e, (void)out;
  return HV_UNREADABLE;
}
HVStatus hv_ax_range(HVElement *e, double *value, double *min, double *max) {
  (void)e, (void)value, (void)min, (void)max;
  return HV_UNREADABLE;
}
HVStatus hv_ax_selection(HVElement *e, int32_t *start, int32_t *length) {
  (void)e, (void)start, (void)length;
  return HV_UNREADABLE;
}
HVStatus hv_ax_select(HVElement *e, int32_t start, int32_t length) {
  (void)e, (void)start, (void)length;
  return HV_UNREADABLE;
}
HVStatus hv_ax_selected_text(HVElement *e, uint16_t **out) {
  (void)e;
  *out = NULL;
  return HV_UNREADABLE;
}
HVStatus hv_ax_press(HVElement *e) {
  (void)e;
  return HV_UNREADABLE;
}
HVStatus hv_ax_focus(HVElement *e) {
  (void)e;
  return HV_UNREADABLE;
}
HVStatus hv_ax_scroll_to(HVElement *e) {
  (void)e;
  return HV_UNREADABLE;
}
