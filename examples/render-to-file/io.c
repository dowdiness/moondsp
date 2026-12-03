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

int32_t moondsp_file_size(const uint8_t *nul_terminated_utf8_path) {
  FILE *f = fopen((const char *)nul_terminated_utf8_path, "rb");
  if (!f) {
    return -1;
  }
  long size = -1;
  if (fseek(f, 0, SEEK_END) == 0) {
    size = ftell(f);
  }
  fclose(f);
  return size >= 0 && size <= INT32_MAX ? (int32_t)size : -1;
}

int32_t moondsp_read_file(const uint8_t *nul_terminated_utf8_path,
                          uint8_t *data, int32_t data_len) {
  FILE *f = fopen((const char *)nul_terminated_utf8_path, "rb");
  if (!f) {
    return -1;
  }
  size_t read = fread(data, 1, (size_t)data_len, f);
  int closed = fclose(f);
  return read == (size_t)data_len && closed == 0 ? 0 : -1;
}
