#ifndef GLUON_ENABLER_STATUS_H
#define GLUON_ENABLER_STATUS_H

#include <stdbool.h>
#include <stddef.h>

/* Pure formatters for JSONL status records. */
size_t enabler_json_escape(const char *src, char *dst, size_t dst_size);
int enabler_format_start_line(char *dst, size_t dst_size, const char *process, const char *steam_build,
                              const char *iso_time);
int enabler_format_feature_line(char *dst, size_t dst_size, const char *feature, const char *state,
                                const char *steam_build, const char *detail, const char *iso_time);

/* Side-effectful writers (create parent directories if needed; ignore I/O errors). */
void enabler_status_reset_and_write_start(const char *status_file, const char *process, const char *steam_build);
void enabler_status_write_start(const char *status_file, const char *process, const char *steam_build);
void enabler_status_write_feature(const char *status_file, const char *feature, const char *state,
                                  const char *steam_build, const char *detail);

#endif
