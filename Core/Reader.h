#ifndef SILENTKEY_READER_H
#define SILENTKEY_READER_H
#include "Context.h"
#include <stdint.h>
#include <stddef.h>

// A reader is owned and used on one serial executor. Any error description
// is written to the caller's buffer, including a terminating nul.
typedef struct SKReader SKReader;
SKReader *sk_open(const char *path, char *error, size_t capacity);
void sk_close(SKReader *reader);
// The caller supplies frames * 5049 floats for the output.
int sk_read(SKReader *reader, const uint8_t *pixels, size_t length,
            float *scores, size_t frames, char *error, size_t capacity);
#endif
