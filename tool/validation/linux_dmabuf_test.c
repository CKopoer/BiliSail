// Test the production descriptor gate even on a runner without a render node.
#include <assert.h>
#include <va/va.h>
#define BILISAIL_VA_IMPORT
#include "wayland_target.h"

int main(void) {
  const uint32_t y = 2048 * 1080;
  VADRMPRIMESurfaceDescriptor valid = {
      .fourcc = VA_FOURCC_NV12,
      .width = 1920,
      .height = 1088,
      .num_layers = 1,
      .num_objects = 1,
      .objects = {{.fd = 4, .size = y + y / 2, .drm_format_modifier = 0}},
      .layers = {{.drm_format = VA_FOURCC_NV12,
                  .num_planes = 2,
                  .object_index = {0, 0},
                  .offset = {0, y},
                  .pitch = {2048, 2048}}}};
  struct bilisail_dmabuf out;
  assert(bilisail_nv12(&valid, 1920, 1080, &out));
  assert(out.fd[1] == 4 && out.offset[1] == y && out.pitch[1] == 2048);
  assert(!bilisail_nv12(&valid, 1920, 1090, &out));
  assert(!bilisail_nv12(&valid, 1919, 1080, &out));

#define REJECT(member, value)                                  \
  do {                                                         \
    VADRMPRIMESurfaceDescriptor bad = valid;                   \
    bad.member = value;                                        \
    assert(!bilisail_nv12(&bad, 1920, 1080, &out));            \
  } while (0)
  REJECT(num_layers, 2);
  REJECT(num_objects, 0);
  REJECT(layers[0].num_planes, 3);
  REJECT(layers[0].drm_format, VA_FOURCC_P010);
  REJECT(layers[0].object_index[1], 1);
  REJECT(layers[0].offset[1], UINT32_MAX);
  REJECT(layers[0].pitch[0], 1919);
  REJECT(objects[0].size, y + y / 2 - 1);
  REJECT(objects[0].fd, -1);
  REJECT(objects[0].drm_format_modifier, UINT64_C(0x00ffffffffffffff));

  valid.num_objects = 2;
  valid.objects[1] = valid.objects[0];
  valid.objects[1].fd = 7;
  valid.layers[0].object_index[1] = 1;
  valid.layers[0].offset[1] = 0;
  assert(bilisail_nv12(&valid, 1920, 1080, &out));
  assert(out.fd[1] == 7 && out.offset[1] == 0);
  REJECT(objects[1].drm_format_modifier, 1);
}
