// SPDX-License-Identifier: AGPL-3.0-or-later
#ifndef RELAY_ENGINE_H
#define RELAY_ENGINE_H
#include <stdint.h>
#include <stddef.h>

int32_t rw_engine_start(const char *data_dir);
void rw_engine_stop(void);
int32_t rw_engine_status(void);
size_t rw_engine_error(uint8_t *out, size_t capacity);
#endif
