#include <stdint.h>
#include <stdio.h>

int32_t moondsp_write_file(const uint8_t *nul_terminated_utf8_path,
                           const uint8_t *data, int32_t data_len) {
  FILE *f = fopen((const char *)nul_terminated_utf8_path, "wb");
  if (!f) {
    return -1;
  }
  size_t wrote = fwrite(data, 1, (size_t)data_len, f);
  int closed = fclose(f);
  return wrote == (size_t)data_len && closed == 0 ? 0 : -1;
}
